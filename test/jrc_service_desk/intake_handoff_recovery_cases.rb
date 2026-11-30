# frozen_string_literal: true

require_relative 'intake_handoff_recovery_fixture'

module IntakeHandoffRecoveryCases
  include IntakeHandoffRecoveryFixture

  def test_explicit_recovery_uses_the_authenticated_operator_and_creates_only_once
    demand, actor = rejected_handoff
    original_source = demand.source_context.deep_dup
    @conversation.update!(status: :resolved)
    enable_empty_remote_search
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      twice = Array.new(2) { recover(demand, actor) }
      assert_equal %w[confirmed confirmed], (twice.map { |receipt| receipt[:state] })
    end
    assert_equal 1, (@remote.writes.count { |verb, type, *_| verb == :post && type == 'Ticket' })
    assert_equal 3, @remote.writes.first.last.fetch('status')
    assert_recovery_identity(demand, actor, original_source)
    assert @conversation.reload.resolved?
    assert_equal @team.id, @conversation.team_id
  end

  def test_deleted_marker_blocks_recovery_and_preserves_the_rejected_record
    demand, actor = rejected_handoff
    checked = []
    @remote.define_singleton_method(:get) do |path, *args|
      if path == 'search/Ticket/'
        deleted = args.fetch(0).fetch('is_deleted')
        checked << deleted
        return deleted.zero? ? { 'totalcount' => 0 } : { 'totalcount' => 1, 'data' => [{ '2' => '99' }] }
      end
      super(path, *args)
    end
    error = JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      assert_raises(JrcServiceDesk::Glpi::Error) { recover(demand, actor) }
    end
    assert_equal 'intake_recovery_remote_match', error.code
    assert_equal [0, 1], checked
    assert_empty @remote.writes
    assert_equal 'rejected', demand.reload.state
    assert_empty demand.delivery_receipts
  end

  def test_recovery_requires_a_live_operational_grant_and_the_original_credential
    demand, actor = rejected_handoff
    JrcServiceDesk::Glpi::Client.stub(:new, ->(*) { flunk 'Authorization must precede source access' }) do
      assert_raises(Pundit::NotAuthorizedError) { recover(demand, @identity) }
      @access_token.update!(token: SecureRandom.hex(32))
      assert_raises(Pundit::NotAuthorizedError) { recover(demand, actor) }
    end
    assert_empty demand.reload.delivery_receipts
  end

  def test_recovery_refuses_a_prior_command_by_any_actor_before_source_access
    demand, actor = rejected_handoff
    result = JrcServiceDesk::Glpi::Execute.new(client_factory: ->(_) { @remote }).call(
      access: JrcServiceDesk::Glpi::Access.new(@identity), operation: 'ticket.create', target_id: nil, entity_id: 0,
      attributes: { 'name' => 'Prior command', 'content' => 'Prior intent', 'type' => 2 },
      idempotency_key: "intake/#{demand.episode_key}/ticket"
    )
    assert result.fetch(:id)
    writes = @remote.writes.size
    error = JrcServiceDesk::Glpi::Client.stub(:new, ->(*) { flunk 'Existing command forbids recovery under another actor' }) do
      assert_raises(JrcServiceDesk::Glpi::Error) { recover(demand, actor) }
    end
    assert_equal 'intake_recovery_already_attempted', error.code
    assert_equal writes, @remote.writes.size
  end

  def test_planned_recovery_with_explicit_new_status_fails_before_creating_a_command
    demand, actor = rejected_handoff
    @remote.rows['TicketTemplate/21/TicketTemplatePredefinedField/'] = [{ 'id' => 1, 'tickettemplates_id' => 21, 'num' => 12, 'value' => '1' }]
    error = JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      assert_raises(JrcServiceDesk::Glpi::Error) { recover(demand, actor) }
    end
    assert_equal 'intake_status_template_conflict', error.code
    assert_empty @remote.writes
    assert_empty demand.reload.delivery_receipts
    assert_nil JrcServiceDesk::GlpiCommand.find_by(account: @account, idempotency_key: "intake/#{demand.episode_key}/ticket")
  end

  def test_http_recovery_requires_positive_confirmation_and_has_no_actor_override
    demand, actor = rejected_handoff
    http = ActionDispatch::Integration::Session.new(Rails.application)
    path = "/api/v1/accounts/#{@account.id}/jrc_service_desk/intake/demands/#{demand.id}/recover_handoff"
    headers = { 'api_access_token' => actor[:user].access_token.token }
    body = { marker: 'Synthetic support request', expected_status: 3, human_confirmation: false }
    JrcServiceDesk::Glpi::Client.stub(:new, ->(*) { flunk 'Invalid requests must not contact GLPI' }) do
      http.post(path, headers: headers, params: body, as: :json)
      assert_equal 409, http.response.status
      http.post(path, headers: headers, params: body.merge(human_confirmation: true, account_user_id: @member.id), as: :json)
      assert_equal 409, http.response.status
    end
    assert_empty demand.reload.delivery_receipts
  end

  def test_recovery_of_another_request_origin_keeps_its_existing_policy
    demand, actor = rejected_handoff
    @remote.rows.fetch('RequestType/8')['name'] = 'Portal'
    error = JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      assert_raises(JrcServiceDesk::Glpi::Error) { recover(demand, actor) }
    end
    assert_equal 'intake_planned_origin_invalid', error.code
    assert_empty demand.reload.delivery_receipts
    assert_empty @remote.writes
  end
end
