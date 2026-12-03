# frozen_string_literal: true

require_relative 'intake_delivery_test_helper'

class IntakeUraInactivityIntegrationTest < IntakeDeliveryTest
  def setup
    super
    @previous_broker_enabled = ENV.fetch('JRC_BROKER_ENABLED', nil)
    ENV['JRC_BROKER_ENABLED'] = 'true'
    @episode = SecureRandom.uuid
    @conversation.messages.create!(message_type: :incoming, content: 'Synthetic test greeting', account: @account, inbox: @inbox,
                                   sender: @conversation.contact, created_at: 11.minutes.ago)
    @test_config = JrcServiceDesk::IntakeConfiguration.create!(
      account: @account, inbox: @inbox, created_by_account_user: @member, revision: 3, catalogue: @catalogue,
      mode: 'on_handoff', enabled: true, current: false, remote_writes_enabled: true,
      mappings: { 'ura_inactivity_test' => { 'entity_id' => 0, 'type' => 2, 'priority' => 2, 'request_type_id' => 8, 'category_id' => 10 } }
    )
    @saved_scope = ENV.fetch('BRANEF_URA_INACTIVITY_TEST_SCOPE', nil)
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, @test_config.id, @conversation.contact_id].join('/')
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'Synthetic origin', 'is_deleted' => 0 }
  end

  def teardown
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = @saved_scope
    ENV['JRC_BROKER_ENABLED'] = @previous_broker_enabled
    super
  end

  def admit(mirror: nil)
    args = { 'command' => 'service_desk_ura_inactivity', 'episode_key' => @episode,
             'configuration_id' => @test_config.id, 'configuration_revision' => @test_config.revision }
    args['mirror'] = mirror if mirror
    event = { 'organization_id' => @organization, 'integration_id' => @integration, 'operation_id' => SecureRandom.uuid,
              'dispatch_proof' => SecureRandom.uuid, 'inbox_id' => @inbox.id.to_s, 'remote_contact_id' => @conversation.contact_id.to_s,
              'expected_control_revision' => @conversation.reload.jrc_effect_control_revision.to_s, 'operation' => 'domain',
              'value_json' => JSON.generate(args) }
    entry = JrcFlowEffects::Apply.new(account: @account, user: @user, access_token: @access_token).call(@conversation.display_id, event)
    JrcServiceDesk::IntakeDemand.find(entry.domain_result.fetch('resource_id'))
  end

  def test_abandonment_uses_one_ticket_and_solution_with_reason_and_no_handoff
    demand = admit
    assert_equal demand.id, admit.id
    repeat_delivery(demand)
    demand.reload
    assert_equal 'confirmed', demand.state, [demand.error_code, demand.delivery_receipts].inspect
    assert_robot_ticket(@remote.rows.fetch("Ticket/#{demand.remote_id}"))
    assert_equal 'ura_inactivity', demand.completion_cause
    assert_resolved_without_handoff
    assert_solution_and_link(demand)
  end

  def assert_robot_ticket(ticket)
    assert_equal 5, ticket.fetch('status')
    assert_equal 10, ticket.fetch('itilcategories_id')
    assert_includes ticket.fetch('content'), 'robô'
  end

  def assert_resolved_without_handoff
    assert @conversation.reload.resolved?
    assert_nil @conversation.team_id
    assert_nil @conversation.assignee_id
  end

  def test_timeout_closes_the_entry_protocol_and_a_new_greeting_starts_another
    before_account = ENV.fetch('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID', nil)
    before_inboxes = ENV.fetch('BRANEF_GLPI_RESOLUTION_INBOX_IDS', nil)
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = @account.id.to_s
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = @inbox.id.to_s
    verify_protocol_across_timeout
  ensure
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = before_account
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = before_inboxes
  end

  def verify_protocol_across_timeout
    message = incoming_greeting(10.minutes.ago)
    attendance = @conversation.branef_attendances.open.sole
    assert_equal message.id, attendance.first_message_id
    demand = admit
    repeat_delivery(demand)
    assert_timeout_receipt(demand.reload, attendance.reload)
    incoming_greeting(Time.current)
    assert_operator attendance.protocol, :!=, @conversation.branef_attendances.open.sole.protocol
  end

  def incoming_greeting(time)
    @conversation.messages.create!(message_type: :incoming, content: 'Olá', account: @account, inbox: @inbox,
                                   sender: @conversation.contact, created_at: time)
  end

  def assert_timeout_receipt(demand, attendance)
    assert_equal 'confirmed', demand.state
    assert_equal demand.remote_id, attendance.remote_id
    assert attendance.closed_at
    title = @remote.rows.fetch("Ticket/#{demand.remote_id}").fetch('name')
    assert_includes title, attendance.protocol
    assert_includes title, @episode
  end

  def repeat_delivery(demand)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) { 2.times { JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id) } }
  end

  def assert_solution_and_link(demand)
    commands = JrcServiceDesk::GlpiCommand.where(account: @account)
    assert_equal 1, commands.where(operation: 'ticket.create').count
    assert_equal 1, commands.where(operation: 'ticket.solve').count
    links = JrcServiceDesk::GlpiReferenceLink.where(account: @account, conversation: @conversation)
    assert_equal([demand.remote_id], links.map { |link| link.glpi_reference.remote_id })
    assert_includes commands.find_by!(operation: 'ticket.solve').request_payload.fetch('content'), 'inatividade'
  end

  def test_uncertain_creation_is_never_repeated
    demand = admit
    @remote.fail_after_create = true
    repeat_delivery(demand)
    assert_equal 'indeterminate', demand.reload.state
    assert_nil demand.completion_cause
    assert_equal 1, JrcServiceDesk::GlpiCommand.where(account: @account, operation: 'ticket.create').count
    assert_equal 0, JrcServiceDesk::GlpiCommand.where(account: @account, operation: 'ticket.solve').count
    assert @conversation.reload.pending?
  end

  def test_manual_takeover_after_timeout_cancels_external_work
    demand = admit
    @conversation.update!(status: :open, assignee_id: @user.id)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) { JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id) }
    assert_equal 'rejected', demand.reload.state
    assert_equal 0, JrcServiceDesk::GlpiCommand.where(account: @account, operation: 'ticket.create').count
    assert @conversation.reload.open?
  end

  def test_a_solution_unconfirmed_at_source_keeps_the_conversation_pending_without_replaying
    demand = admit
    @remote.skip_solution_status = true
    repeat_delivery(demand)
    assert_equal 'partial', demand.reload.state
    assert demand.remote_id
    assert_nil demand.completion_cause
    assert @conversation.reload.pending?
    assert_single_post('Ticket')
    assert_single_post('ITILSolution')
    assert_equal false, @remote.rows.fetch("Ticket/#{demand.remote_id}").fetch('content').include?('Solucionado')
  end

  def assert_single_post(itemtype)
    assert_equal(1, @remote.writes.count { |verb, type, *_| verb == :post && type == itemtype })
  end

  def test_an_unselected_mandatory_category_prevents_creation
    # Represent the format of an immutable snapshot published before category was mandatory.
    mappings = @test_config.mappings.deep_dup
    mappings.fetch('ura_inactivity_test').delete('category_id')
    @test_config = @test_config.dup
    @test_config.update!(revision: 4, mappings: mappings)
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, @test_config.id, @conversation.contact_id].join('/')
    demand = admit
    repeat_delivery(demand)
    assert_equal 'rejected', demand.reload.state
    assert_equal 'ura_template_requires_classification', demand.error_code
    assert_empty @remote.writes
  end

  def test_unselected_scope_rejects_the_command
    ENV.delete('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    assert_raises(Pundit::NotAuthorizedError) { admit }
  end

  def test_a_delayed_physical_mirror_requires_the_exact_inbound_and_ten_elapsed_minutes
    marker = SecureRandom.uuid
    @conversation.messages.create!(
      message_type: :incoming, content: 'Synthetic delayed mirror', account: @account, inbox: @inbox,
      sender: @conversation.contact, content_attributes: { 'jrc_broker_message_id' => marker }, created_at: 9.minutes.ago
    )
    admitted_at = (11.minutes.ago.to_r * 1000).floor
    assert_raises(Pundit::NotAuthorizedError) { admit(mirror: { 'id' => SecureRandom.uuid, 'admitted_at_ms' => admitted_at }) }
    assert_raises(Pundit::NotAuthorizedError) { admit(mirror: { 'id' => marker, 'admitted_at_ms' => (9.minutes.ago.to_r * 1000).floor }) }
    assert_equal 'queued', admit(mirror: { 'id' => marker, 'admitted_at_ms' => admitted_at }).state
  end

  def test_temporary_snapshot_cannot_become_the_default
    assert_equal false, @test_config.update(current: true)
    assert_equal false, @test_config.reload.current?
  end

  def test_only_an_opted_in_broker_sees_the_abandonment_capability
    scoped = JrcDomainCommands::Scope.new(@authority.authorize!)
    %w[1 2].each do |protocol|
      assert_equal false, scoped.commands(inbox: @inbox, intake_protocol: protocol).include?('service_desk_ura_inactivity')
    end
    assert_includes scoped.commands(inbox: @inbox, intake_protocol: '3'), 'service_desk_ura_inactivity'
  end

  def test_a_recent_reply_fences_an_already_enqueued_timeout
    @conversation.messages.create!(message_type: :incoming, content: 'Synthetic reply', account: @account, inbox: @inbox,
                                   sender: @conversation.contact)
    @conversation.messages.create!(message_type: :incoming, content: 'Synthetic older import', account: @account, inbox: @inbox,
                                   sender: @conversation.contact, created_at: 20.minutes.ago)
    assert_raises(Pundit::NotAuthorizedError) { admit }
    assert_equal 0, JrcServiceDesk::IntakeDemand.where(account: @account, episode_key: @episode).count
  end

  def test_classified_handoff_keeps_the_same_protocol_in_glpi_content
    args = @arguments.merge('configuration_id' => @delivery_configuration.id, 'configuration_revision' => 2, 'episode_key' => @episode)
    outcome = JrcServiceDesk::Intake::Submission.new.call(authority: @authority, conversation: @conversation, arguments: args,
                                                          handoff_operation_id: SecureRandom.uuid)
    record = JrcServiceDesk::IntakeDemand.find(outcome.fetch(:id))
    assert_includes JrcServiceDesk::Intake::Mapping.new(record).content, "Protocolo: #{@episode}"
    assert_equal 1, JrcServiceDesk::IntakeDemand.where(account: @account, episode_key: @episode).count
  end
end
