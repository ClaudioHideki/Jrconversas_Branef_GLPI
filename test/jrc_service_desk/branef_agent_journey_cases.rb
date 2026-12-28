# frozen_string_literal: true

module BranefAgentJourneyCases
  module TechnicianProfile
    def collection(path, *)
      return [{ 'id' => 2, 'users_id' => 88, 'entities_id' => 0 }] if path == 'User/88/Profile_User/'

      super
    end
  end

  def as_mapped_agent
    @member.update!(role: 'agent')
    InboxMember.find_or_create_by!(inbox: @inbox, user: @user)
    @connection.update!(user_mappings: [{ 'account_user_id' => @member.id, 'glpi_user_id' => 88 }])
    @remote.extend(TechnicianProfile)
    @remote.rows['User/88'] = { 'id' => 88, 'name' => 'Synthetic technician', 'is_active' => 1 }
    @remote.rows['Group/21'] = @remote.rows.fetch('Group/20').merge('id' => 21)
    previous = ENV['BRANEF_GLPI_N3_GROUP_ID']
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = '21'
    incoming('Synthetic customer request')
    @conversation.update!(status: :open, assignee: @user)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) { yield }
  ensure
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = previous
  end

  def agent_action(intent)
    http = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'api_access_token' => @access_token.token }
    http.get(resolution_path, headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    preview = JSON.parse(http.response.body)
    params = { configuration_id: preview.fetch('configuration_id'), route_index: 0, subject: 'Synthetic request',
               requester_email: 'client@example.org', intent: intent, protocol: preview.fetch('protocol') }
    params[:solution] = 'Synthetic solution' if intent == 'resolve'
    http.post(resolution_path, params: params, headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    cycle = @conversation.branef_attendances.sole
    2.times { JrcServiceDesk::BranefResolutionJob.perform_now(cycle.id) }
    assert_equal 'confirmed', cycle.reload.state, [cycle.error_code, cycle.remote_id,
      JrcServiceDesk::GlpiCommand.where(account_id: @account.id).pluck(:operation, :state, :error_code)].inspect
    assert_equal 1, ticket_creations.size
    @remote.rows.fetch("Ticket/#{cycle.remote_id}")
  end

  def test_agent_can_resolve_as_technician_without_becoming_the_requester
    as_mapped_agent do
      ticket = agent_action('resolve')
      assert_equal 5, ticket.fetch('status').to_i
      assert_equal 88, ticket.fetch('_users_id_assign').to_i
      assert_equal 77, ticket.fetch('_users_id_requester').to_i
    end
  end

  def test_agent_can_create_and_escalate_to_the_n3_group_once
    as_mapped_agent do
      ticket = agent_action('plan')
      assert_equal 1, ticket.fetch('status').to_i
      assert_equal 21, ticket.fetch('_groups_id_assign').to_i
      assert_nil ticket['_users_id_assign']
      access = JrcServiceDesk::Glpi::Access.new(account: @account, user: @user, account_user: @member).ready!
      assert_raises(Pundit::NotAuthorizedError) { access.authorize_ticket!(@remote, ticket) }
      cycle = @conversation.branef_attendances.sole
      JrcServiceDesk::BranefResolution::EscalationReceipt.set(attendance: cycle) do
        access.authorize_ticket!(@remote, ticket)
        assert_raises(Pundit::NotAuthorizedError) { access.authorize_ticket!(@remote, ticket.merge('name' => 'Other protocol')) }
        original = @remote.method(:collection)
        without_group = ->(path, *args) { path.end_with?('/Group_Ticket/') ? [] : original.call(path, *args) }
        @remote.stub(:collection, without_group) do
          assert_raises(Pundit::NotAuthorizedError) { access.authorize_ticket!(@remote, ticket) }
        end
      end
      ticket['status'] = 5
      simulate_solution(cycle)
      assert_equal 1, @conversation.messages.where(private: true).where('content LIKE ?', '%Synthetic N3 solution%').count
    end
  end
end
