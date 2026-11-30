# frozen_string_literal: true

require_relative 'intake_delivery_test_helper'

# Integration scenarios deliberately keep transaction and delivery assertions together.
# rubocop:disable Metrics/AbcSize, Rails/RefuteMethods
class IntakeHandoffIntegrationTest < IntakeDeliveryTest
  def setup
    super
    @team = Team.create!(account: @account, name: 'Synthetic support', allow_auto_assign: false)
    @handoff = @arguments.merge('command' => 'service_desk_handoff', 'phase' => 'handoff',
                                'configuration_id' => @delivery_configuration.id, 'configuration_revision' => 2, 'episode_key' => SecureRandom.uuid,
                                'target' => { 'team_id' => @team.id, 'agent_id' => nil })
    @effect = { 'organization_id' => @organization, 'integration_id' => @integration,
                'operation_id' => SecureRandom.uuid, 'dispatch_proof' => SecureRandom.uuid, 'inbox_id' => @inbox.id.to_s,
                'remote_contact_id' => @conversation.contact_id.to_s,
                'expected_control_revision' => @conversation.reload.jrc_effect_control_revision.to_s,
                'operation' => 'domain', 'value_json' => JSON.generate(@handoff) }
    @apply = JrcFlowEffects::Apply.new(account: @account, user: @user, access_token: @access_token)
  end

  def test_handoff_commits_before_any_glpi_request_and_delivery_survives_human_control
    receipt = JrcServiceDesk::Glpi::Client.stub(:new, ->(*) { flunk 'Handoff must never wait for GLPI' }) do
      @apply.call(@conversation.display_id, @effect)
    end
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
    assert_nil @conversation.assignee_agent_bot_id
    demand = JrcServiceDesk::IntakeDemand.find(receipt.domain_result.dig('intake', 'id'))
    assert_equal 'queued', demand.state
    assert(ActiveJob::Base.queue_adapter.enqueued_jobs.any? { |job| job[:job] == JrcServiceDesk::IntakeDeliveryJob && job[:args] == [demand.id] })
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      result = JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
      assert_equal 'confirmed', result[:state], result.inspect
    end
    assert_equal @team.id, @conversation.reload.team_id
    assert @conversation.open?
  end

  def test_glpi_timeout_keeps_the_human_handoff_and_never_reposts
    receipt = @apply.call(@conversation.display_id, @effect)
    demand = JrcServiceDesk::IntakeDemand.find(receipt.domain_result.dig('intake', 'id'))
    @remote.fail_after_create = true
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      first = JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
      assert_equal 'indeterminate', first[:state], first.inspect
      JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
    end
    assert_equal 1, @remote.writes.size
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
  end

  def test_explicit_recovery_uses_the_authenticated_operator_and_creates_only_once
    demand, actor = rejected_handoff
    original_source = demand.source_context.deep_dup
    @conversation.update!(status: :resolved)
    @remote.define_singleton_method(:get) do |path, *args|
      return { 'totalcount' => 0, 'data' => [] } if path == 'search/Ticket/'

      super(path, *args)
    end
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      twice = Array.new(2) { recover(demand, actor) }
      assert_equal %w[confirmed confirmed], twice.map { |receipt| receipt[:state] }
    end
    assert_equal 1, @remote.writes.count { |verb, type, _id, _input| verb == :post && type == 'Ticket' }
    assert_equal 3, @remote.writes.first.last.fetch('status')
    demand.reload
    assert_equal original_source, demand.source_context
    assert_equal @member.id, demand.account_user_id
    assert_equal actor[:account_user].id, demand.delivery_receipts.fetch('recovery').fetch('account_user_id')
    command = JrcServiceDesk::GlpiCommand.find_by!(account: @account, idempotency_key: "intake/#{demand.episode_key}/ticket")
    assert_equal actor[:account_user].id, command.account_user_id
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
    refute JrcServiceDesk::GlpiCommand.exists?(account: @account, idempotency_key: "intake/#{demand.episode_key}/ticket")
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

  def rejected_handoff
    mappings = @delivery_configuration.mappings.deep_dup
    mappings.fetch('routes').first.merge!('creation_attributes' => true, 'request_type_id' => 8)
    configuration = JrcServiceDesk::IntakeConfiguration.create!(
      account: @account, inbox: @inbox, created_by_account_user: @member, revision: 3, catalogue: @catalogue,
      mode: 'on_handoff', enabled: true, remote_writes_enabled: true, mappings: mappings
    )
    @effect['value_json'] = JSON.generate(@handoff.merge('configuration_id' => configuration.id, 'configuration_revision' => 3))
    receipt = @apply.call(@conversation.display_id, @effect)
    demand = JrcServiceDesk::IntakeDemand.find(receipt.domain_result.dig('intake', 'id'))
    membership = JrcServiceDesk::UnitMembership.find_by!(account: @account, unit: @unit, account_user: @member)
    membership.update!(active: false)
    result = JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
    assert_equal 'intake_not_authorized', result.fetch(:error_code)
    user = User.new(name: 'Recovery operator', email: "#{SecureRandom.hex(8)}@example.invalid",
                    password: 'Synthetic-Lab-Only123!', provider: 'email')
    user.skip_confirmation!
    user.save!
    member = AccountUser.create!(account: @account, user: user, role: 'administrator')
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: member, active: true)
    @remote.rows.fetch('ITILCategory/10')['tickettemplates_id_demand'] = 21
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'WhatsApp' }
    @remote.rows['getActiveEntities/'] = { 'active_entity' => { 'active_entities' => [{ 'id' => 0 }] } }
    @remote.rows['TicketTemplate/21'] = { 'id' => 21, 'entities_id' => 0, 'is_recursive' => 0, 'date_mod' => 'v1' }
    @remote.rows['TicketTemplate/21/TicketTemplatePredefinedField/'] = []
    @remote.define_singleton_method(:collection) do |path, *args|
      return rows.fetch(path) if path == 'TicketTemplate/21/TicketTemplatePredefinedField/'

      super(path, *args)
    end
    [demand.reload, { account: @account, user: user, account_user: member }]
  end

  def recover(demand, actor)
    JrcServiceDesk::Intake::Delivery.new.recover(demand: demand, operator_context: actor,
                                                 marker: 'Synthetic support request', expected_status: 3)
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

  def test_invalid_collection_still_reaches_humans_with_a_private_warning
    @effect['value_json'] = JSON.generate(@handoff.deep_merge('input' => { 'email' => 'invalid' }))
    receipt = @apply.call(@conversation.display_id, @effect)
    assert_nil receipt.domain_result['intake']
    assert_equal 'intake_collection_invalid', receipt.domain_result['error_code']
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
    assert @conversation.messages.exists?(private: true)
    assert_empty @remote.writes
  end

  def test_replay_after_lost_response_does_not_register_or_handoff_again
    first = @apply.call(@conversation.display_id, @effect)
    demands = JrcServiceDesk::IntakeDemand.where(account: @account).count
    notes = @conversation.messages.where(private: true).count
    second = @apply.call(@conversation.display_id, @effect)
    assert_equal first.id, second.id
    assert_equal demands, JrcServiceDesk::IntakeDemand.where(account: @account).count
    assert_equal notes, @conversation.messages.where(private: true).count
  end

  def test_foreign_team_never_changes_conversation_or_registers_intake
    foreign = Team.create!(account: Account.create!(name: 'Other account'), name: 'Foreign')
    @effect['value_json'] = JSON.generate(@handoff.deep_merge('target' => { 'team_id' => foreign.id }))
    assert_raises(ActiveRecord::RecordNotFound) { @apply.call(@conversation.display_id, @effect) }
    assert @conversation.reload.pending?
    assert_nil @conversation.team_id
  end

  def test_handoff_admission_does_not_override_credential_revocation
    receipt = @apply.call(@conversation.display_id, @effect)
    demand = JrcServiceDesk::IntakeDemand.find(receipt.domain_result.dig('intake', 'id'))
    @access_token.destroy!
    result = JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
    assert_equal 'rejected', result[:state]
    assert_empty @remote.writes
    assert_equal @team.id, @conversation.reload.team_id
  end

  def test_glpi_permission_denial_does_not_undo_human_assignment
    receipt = @apply.call(@conversation.display_id, @effect)
    @remote.denied = true
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      result = JrcServiceDesk::Intake::Delivery.new.call(demand_id: receipt.domain_result.dig('intake', 'id'))
      assert_equal 'rejected', result[:state], result.inspect
    end
    assert_empty @remote.writes
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
  end

  def test_another_demand_cannot_reuse_the_handoff_admission
    @apply.call(@conversation.display_id, @effect)
    @demand.update!(source_context: @demand.source_context.merge('handoff_operation_id' => @effect.fetch('operation_id')))
    result = JrcServiceDesk::Intake::Delivery.new.call(demand_id: @demand.id)
    assert_equal 'rejected', result[:state]
    assert_empty @remote.writes
    assert_equal @team.id, @conversation.reload.team_id
  end

  def test_disabled_intake_configuration_still_transfers_without_enqueuing_a_glpi_request
    @configuration.update!(enabled: false)
    @delivery_configuration.update!(enabled: false)
    http = ActionDispatch::Integration::Session.new(Rails.application)
    http.get("/api/v1/accounts/#{@account.id}/jrc_domain_commands/capabilities",
             params: { inbox_id: @inbox.id, organization_id: @organization, integration_id: @integration, intake_protocol: '2' },
             headers: { 'api_access_token' => @access_token.token })
    assert_equal 200, http.response.status
    assert_includes JSON.parse(http.response.body).fetch('commands'), 'service_desk_handoff'
    receipt = @apply.call(@conversation.display_id, @effect)
    assert_nil receipt.domain_result['intake']
    assert_equal 'intake_not_ready', receipt.domain_result['error_code']
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
    assert_empty @remote.writes
  end

  def test_missing_current_intake_configuration_still_advertises_handoff
    @configuration.update!(current: false)
    http = ActionDispatch::Integration::Session.new(Rails.application)
    http.get("/api/v1/accounts/#{@account.id}/jrc_domain_commands/capabilities",
             params: { inbox_id: @inbox.id, organization_id: @organization, integration_id: @integration, intake_protocol: '2' },
             headers: { 'api_access_token' => @access_token.token })
    assert_equal 200, http.response.status
    commands = JSON.parse(http.response.body).fetch('commands')
    assert_includes commands, 'service_desk_handoff'
    refute_includes commands, 'service_desk_intake'
  end

  def test_invalid_rendered_capture_routes_to_humans_for_manual_review
    @effect['value_json'] = JSON.generate(@handoff.merge('input' => {}, 'capture_error' => 'intake_capture_invalid'))
    receipt = @apply.call(@conversation.display_id, @effect)
    assert_nil receipt.domain_result['intake']
    assert_equal 'intake_capture_invalid', receipt.domain_result['error_code']
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
    assert_empty @remote.writes
  end

  def test_oversized_capture_routes_to_humans_without_inventing_or_truncating_a_ticket
    @effect['value_json'] = JSON.generate(@handoff.merge('input' => {}, 'capture_error' => 'intake_capture_too_large'))
    receipt = @apply.call(@conversation.display_id, @effect)
    assert_nil receipt.domain_result['intake']
    assert_equal 'intake_capture_too_large', receipt.domain_result['error_code']
    assert @conversation.reload.open?
    assert_equal @team.id, @conversation.team_id
    assert_empty @remote.writes
  end
end
# rubocop:enable Metrics/AbcSize, Rails/RefuteMethods
