# frozen_string_literal: true

require_relative 'branef_ticket_actions_integration'

class BranefSlaReadbackIntegrationTest < BranefTicketActionsIntegrationTest
  def self.runnable_methods = super & instance_methods(false).map(&:to_s)

  def setup
    super
    @remote.rows['SLA/31'] = @remote.rows.fetch('SLA/30').merge('id' => 31, 'slms_id' => 41)
    @remote.rows['SLM/41'] = @remote.rows.fetch('SLM/40').merge('id' => 41)
    original = @remote.method(:write!)
    source = @remote
    @remote.define_singleton_method(:write!) do |verb, type, id, input|
      result = original.call(verb, type, id, input)
      source.rows.fetch('Ticket/501')['slas_id_ttr'] = 31 if verb == :post && type == 'Ticket'
      result
    end
  end

  def test_source_equivalent_sla_is_confirmed_and_original_intent_is_preserved
    with_planned_ticket do |attendance, _request, _params|
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      command = creation_command(attendance)
      assert_equal 'succeeded', command.state
      assert_equal 30, command.request_payload.fetch('slas_id_ttr')
      assert_equal 31, @remote.rows.fetch('Ticket/501').fetch('slas_id_ttr')
      replacement = command.result.fetch('source_sla_substitutions').fetch('slas_id_ttr')
      assert_equal 30, replacement.fetch('requested_id')
      assert_equal 31, replacement.fetch('applied_id')
      assert_equal 5, replacement.fetch('duration')
      assert_equal 'days', replacement.fetch('unit')
      assert_equal 1, ticket_creations.size
    end
  end

  { 'duration' => ['SLA/31', 'number_time', 6],
    'purpose' => ['SLA/31', 'type', 1],
    'entity' => ['SLA/31', 'entities_id', 999],
    'deleted' => ['SLA/31', 'is_deleted', 1],
    'end_of_day' => ['SLA/31', 'end_of_working_day', 1],
    'calendar' => ['SLM/41', 'calendars_id', 9],
    'ticket_calendar' => ['SLM/41', 'use_ticket_calendar', 1] }.each do |label, (path, field, value)|
    define_method("test_changed_#{label}_is_not_a_confirmed_substitution") do
      @remote.rows.fetch(path)[field] = value
      with_planned_ticket do |attendance, _request, _params|
        assert_equal 'needs_attention', attendance.reload.state
        assert_equal 'indeterminate', creation_command(attendance).state
        assert_equal 1, ticket_creations.size
      end
    end
  end

  def test_other_account_cannot_accept_the_same_source_substitution
    with_planned_ticket(deliver: false) do |attendance, _request, _params|
      ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = (@account.id + 100).to_s
      command = JrcServiceDesk::Glpi::Execute.new(client_factory: ->(_) { @remote }).call(
        access: JrcServiceDesk::Glpi::Access.new(@identity), operation: 'ticket.create', target_id: nil, entity_id: 0,
        attributes: { 'name' => 'Synthetic unrelated', 'content' => 'Synthetic description', 'slas_id_ttr' => 30,
                      'status' => 3, 'requesttypes_id' => 8 },
        idempotency_key: "branef-resolution/#{attendance.protocol}/plan/create", planned_intake_status: true)
      assert_equal 'indeterminate', command[:state]
      assert_equal 'write_not_confirmed', command[:error_code]
    end
  end

  def test_source_can_use_an_equivalent_sla_from_an_already_authorized_other_entity
    @connection.update!(entity_mappings: [{ 'entity_id' => 0, 'unit_id' => @unit.id }, { 'entity_id' => 8, 'unit_id' => @unit.id }])
    @remote.rows['Entity/8'] = { 'id' => 8, 'entities_id' => 0 }
    @remote.rows['SLA/31']['entities_id'] = 8
    @remote.rows['SLM/41']['entities_id'] = 8
    with_planned_ticket do |attendance, _request, _params|
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      replacement = creation_command(attendance).result.fetch('source_sla_substitutions').fetch('slas_id_ttr')
      assert_equal 8, replacement.fetch('applied_entity_id')
      assert_equal 1, ticket_creations.size
    end
  end

  def test_both_first_response_and_resolution_substitutions_are_confirmed_separately
    @remote.rows['SLA/32'] = @remote.rows.fetch('SLA/30').merge('id' => 32, 'type' => 1, 'number_time' => 4, 'definition_time' => 'hour')
    @remote.rows['SLA/33'] = @remote.rows.fetch('SLA/32').merge('id' => 33, 'slms_id' => 41)
    mappings = @delivery_configuration.mappings.deep_dup
    route = mappings.fetch('routes').first
    route.delete('sla')
    route['slas'] = { 'own' => { 'id' => 32, 'purpose' => 'own', 'calendar_id' => 0,
                               'expected' => { 'duration' => 4, 'unit' => 'hours' } },
                     'resolve' => { 'id' => 30, 'purpose' => 'resolve', 'calendar_id' => 0 } }
    @delivery_configuration.update!(current: false)
    @delivery_configuration = @delivery_configuration.dup.tap do |revision|
      revision.assign_attributes(current: true, revision: 4, mappings: mappings)
      revision.save!
    end
    original = @remote.method(:write!)
    source = @remote
    @remote.define_singleton_method(:write!) do |verb, type, id, input|
      result = original.call(verb, type, id, input)
      source.rows.fetch('Ticket/501')['slas_id_tto'] = 33 if verb == :post && type == 'Ticket'
      result
    end
    with_planned_ticket do |attendance, _request, _params|
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      substitutions = creation_command(attendance).result.fetch('source_sla_substitutions')
      assert_equal %w[slas_id_tto slas_id_ttr], substitutions.keys.sort
      assert_equal 'own', substitutions.fetch('slas_id_tto').fetch('purpose')
      assert_equal 4, substitutions.fetch('slas_id_tto').fetch('duration')
      assert_equal 'resolve', substitutions.fetch('slas_id_ttr').fetch('purpose')
      assert_equal 1, ticket_creations.size
    end
  end

  def test_unrelated_creation_key_remains_strict_inside_the_selected_account
    with_planned_ticket(deliver: false) do |_attendance, _request, _params|
      receipt = JrcServiceDesk::Glpi::Execute.new(client_factory: ->(_) { @remote }).call(
        access: JrcServiceDesk::Glpi::Access.new(@identity), operation: 'ticket.create', target_id: nil, entity_id: 0,
        attributes: { 'name' => 'Synthetic unrelated', 'content' => 'Synthetic description', 'slas_id_ttr' => 30,
                      'status' => 3, 'requesttypes_id' => 8 },
        idempotency_key: 'synthetic-manual-create', planned_intake_status: true)
      assert_equal 'indeterminate', receipt[:state]
      assert_equal 'write_not_confirmed', receipt[:error_code]
      assert_equal 1, ticket_creations.size
    end
  end

  def test_unknown_remote_id_stays_blocked_without_another_creation
    with_planned_ticket do |attendance, request, params|
      command = creation_command(attendance)
      command.update!(state: 'indeterminate', error_code: 'write_not_confirmed', remote_id: nil)
      attendance.update!(state: 'needs_attention', error_code: 'write_not_confirmed', remote_id: nil)
      error = assert_raises(JrcServiceDesk::Glpi::Error) { request.submit(params) }
      assert_equal 'resolution_recovery_requires_reconciliation', error.code
      assert_equal 'needs_attention', attendance.reload.state
      assert_equal 1, ticket_creations.size
    end
  end

  def test_other_fields_still_require_exact_readback
    original = @remote.method(:write!)
    source = @remote
    @remote.define_singleton_method(:write!) do |verb, type, id, input|
      result = original.call(verb, type, id, input)
      source.rows.fetch('Ticket/501')['name'] = 'Synthetic wrong title' if verb == :post && type == 'Ticket'
      result
    end
    with_planned_ticket do |attendance, _request, _params|
      assert_equal 'needs_attention', attendance.reload.state
      assert_equal 'write_not_confirmed', attendance.error_code
      assert_equal 1, ticket_creations.size
    end
  end

  def test_reconcile_existing_creation_then_solve_uses_one_ticket_and_keeps_the_audit_payload
    with_planned_ticket(deliver: false) do |attendance, request, params|
      # Reproduce a receipt from the previous release, which required the exact SLA ID.
      original_factory = JrcServiceDesk::Glpi::Execute.method(:new)
      factory = lambda do |**args|
        executor = original_factory.call(**args)
        executor.define_singleton_method(:verify_readback!) do |*|
          raise JrcServiceDesk::Glpi::Error.new('write_not_confirmed')
        end
        executor
      end
      JrcServiceDesk::Glpi::Execute.stub(:new, factory) { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_equal 'needs_attention', attendance.reload.state
      command = creation_command(attendance)
      assert_equal 'indeterminate', command.state
      fingerprint = command.fingerprint
      payload = command.request_payload.deep_dup
      protocol = attendance.protocol
      recovered = request.submit(params)
      assert_equal attendance.id, recovered.id
      assert_equal 'queued', recovered.reload.state
      assert_equal 'succeeded', command.reload.state
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      assert_equal 501, attendance.remote_id
      assert_equal protocol, attendance.protocol
      assert_equal fingerprint, command.reload.fingerprint
      assert_equal payload, command.request_payload
      incoming('Synthetic final confirmation')
      request.submit(params.merge(intent: 'resolve', solution: 'Synthetic problem resolved'))
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_equal 5, @remote.rows.fetch('Ticket/501').fetch('status')
      assert_equal 1, ticket_creations.size
    end
  end

  private

  def creation_command(attendance)
    JrcServiceDesk::GlpiCommand.find_by!(account_id: @account.id, account_user: @member,
      idempotency_key: "branef-resolution/#{attendance.protocol}/plan/create")
  end

  def with_planned_ticket(deliver: true)
    incoming('Synthetic customer request')
    @conversation.update!(status: :open)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan' }
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = request.submit(params)
      JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) if deliver
      yield attendance, request, params
    end
  end
end
