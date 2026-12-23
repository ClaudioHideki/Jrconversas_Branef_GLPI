# frozen_string_literal: true

# Keep the complete two-action journey in one example so its single ticket and protocol are asserted together.
# rubocop:disable Metrics/AbcSize, Metrics/MethodLength

require_relative 'branef_resolution_integration'
require_relative 'branef_n3_rule_cases'

class BranefTicketActionsIntegrationTest < BranefResolutionIntegrationTest
  include BranefN3RuleCases

  def test_ticket_can_continue_at_n3_while_next_customer_message_starts_a_new_protocol
    incoming('Synthetic opening')
    @conversation.update!(status: :open, assignee: @user)
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = '21'
    @remote.rows['Group/21'] = @remote.rows.fetch('Group/20').merge('id' => 21)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request',
               protocol: request.preview.fetch(:protocol), requester_email: 'client@example.org', intent: 'plan' }
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      JrcServiceDesk::Intake::ResolvedMenuReentry.stub(:menu_selected?, true) do
        previous = request.submit(params)
        assert @conversation.reload.snoozed?
        JrcServiceDesk::BranefResolutionJob.perform_now(previous.id)
        assert @conversation.reload.resolved?
        assert previous.reload.closed_at
        assert JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation, previous)
        ticket = @remote.rows.fetch("Ticket/#{previous.remote_id}")
        assert_equal 1, ticket.fetch('status').to_i
        @conversation.update!(status: :pending, assignee: nil)
        incoming('Another request')
        current = @conversation.branef_attendances.open.sole
        refute_equal previous.protocol, current.protocol
        ticket['status'] = 5
        simulate_solution(previous)
        assert previous.reload.resolution['n3_return']
        assert_equal 1, @conversation.messages.where(private: true).where('content LIKE ?', '%Synthetic N3 solution%').count
        assert_equal current.id, @conversation.branef_attendances.open.sole.id
        assert @conversation.reload.pending?
        assert_nil current.reload.remote_id
      end
    end
  ensure
    ENV.delete('BRANEF_GLPI_N3_GROUP_ID')
  end

  def test_new_input_during_ticket_creation_keeps_human_control
    incoming('Synthetic request')
    @conversation.update!(status: :open, assignee: @user)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan' }
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      JrcServiceDesk::Intake::ResolvedMenuReentry.stub(:menu_selected?, true) do
        previous = request.submit(params)
        incoming('Additional information')
        JrcServiceDesk::BranefResolutionJob.perform_now(previous.id)
        assert_equal 'confirmed', previous.reload.state
        assert_nil previous.closed_at
        refute @conversation.reload.resolved?
      end
    end
  end

  def test_escalation_keeps_support_owner_and_imports_solution_once
    incoming('Synthetic escalation')
    @conversation.update!(status: :open, assignee: @user)
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = '21'
    @remote.rows['Group/21'] = @remote.rows.fetch('Group/20').merge('id' => 21)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request',
               protocol: request.preview.fetch(:protocol), requester_email: 'client@example.org', intent: 'plan' }
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = request.submit(params)
      JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id)
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      ticket = @remote.rows.fetch("Ticket/#{attendance.remote_id}")
      assert_equal 21, ticket.fetch('_groups_id_assign').to_i
      assert_equal true, ticket.fetch('_do_not_compute_status')
      groups = @remote.collection("Ticket/#{attendance.remote_id}/Group_Ticket/")
      assert_equal([21], groups.select { |row| row['type'].to_i == 2 }.map { |row| row['groups_id'].to_i })
      assert_equal 1, ticket.fetch('status').to_i
      assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(params.merge(intent: 'resolve')) }
      verify_read_only_recovery(attendance, ticket)
      ticket['status'] = 6
      simulate_solution(attendance)
      assert_equal @user.id, @conversation.reload.assignee_id
      assert_equal 1, @conversation.messages.where(private: true).where('content LIKE ?', '%Synthetic N3 solution%').count
      request.submit(params.merge(intent: 'resolve', solution: 'Confirmed'))
      JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id)
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      assert_equal 6, ticket.fetch('status')
      assert_equal 1, ticket_creations.size
    end
  ensure
    ENV.delete('BRANEF_GLPI_N3_GROUP_ID')
  end

  def verify_read_only_recovery(attendance, ticket)
    attendance.update!(state: 'needs_attention', error_code: 'n3_group_unconfirmed')
    original_name = ticket.fetch('name')
    writes = @remote.writes.size
    ticket['name'] = '[OTHER] Unrelated'
    JrcServiceDesk::BranefN3ReturnJob.perform_now(attendance.id)
    assert_equal 'needs_attention', attendance.reload.state
    ticket['name'] = original_name
    JrcServiceDesk::BranefN3ReturnJob.perform_now(attendance.id)
    assert_equal 'confirmed', attendance.reload.state
    assert_nil attendance.error_code
    assert_equal writes, @remote.writes.size
  end

  def simulate_solution(attendance)
    original = @remote.method(:collection)
    solution = { 'id' => 15, 'itemtype' => 'Ticket', 'items_id' => attendance.remote_id, 'content' => 'Synthetic N3 solution' }
    query = lambda do |path, *args|
      path == "Ticket/#{attendance.remote_id}/ITILSolution/" ? [solution] : original.call(path, *args)
    end
    @remote.stub(:collection, query) do
      2.times { JrcServiceDesk::BranefN3ReturnJob.perform_now(attendance.id) }
    end
  end

  def test_escalation_requires_current_protocol_and_email
    incoming('Synthetic support request')
    @conversation.update!(status: :open, assignee: @user)
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = '21'
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan' }
    error = JrcServiceDesk::BranefResolution::Invalid
    assert_equal 'conversation_changed', assert_raises(error) { request.submit(params.merge(protocol: 'stale')) }.message
    params[:protocol] = request.preview.fetch(:protocol)
    assert_equal 'requester_required', assert_raises(error) { request.submit(params) }.message
    assert_equal 'invalid_requester', assert_raises(error) { request.submit(params.merge(requester_email: 'invalid')) }.message
    invalid = params.merge(requester_email: 'client@example.org', escalation_group_id: 999)
    assert_equal 'invalid_escalation_group', assert_raises(error) { request.submit(invalid) }.message
    assert_empty @remote.writes
    assert @conversation.reload.open?
  ensure
    ENV.delete('BRANEF_GLPI_N3_GROUP_ID')
  end

  def test_open_ticket_keeps_attendance_waiting_and_resolver_solves_the_same_ticket
    incoming('Synthetic support request')
    @conversation.update!(status: :open, assignee: @user)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic access request' }
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      first = request.submit(params.merge(intent: 'plan'))
      assert @conversation.reload.snoozed?
      assert_nil first.closed_at
      JrcServiceDesk::BranefResolutionJob.perform_now(first.id)
      assert_equal 'confirmed', first.reload.state, first.error_code
      assert_equal 3, @remote.rows.fetch("Ticket/#{first.remote_id}")['status']
      draft = request.preview
      assert_equal 0, draft[:route_index]
      assert_equal 'Synthetic access request', draft[:subject]
      request.submit(params.merge(intent: 'plan'))
      assert_equal 1, ticket_creations.size
      incoming('Synthetic customer follow-up')
      assert @conversation.reload.open?
      assert_equal first.id, @conversation.branef_attendances.open.sole.id
      write_message(:outgoing, @user, 'Synthetic problem resolved')
      closed = request.submit(params.merge(intent: 'resolve', solution: 'Synthetic solution'))
      assert_equal first.id, closed.id
      assert @conversation.reload.resolved?
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(closed.id) }
      assert_equal 'confirmed', closed.reload.state, closed.error_code
      assert_equal first.remote_id, closed.remote_id
      assert_equal 1, ticket_creations.size
      assert_equal 5, @remote.rows.fetch("Ticket/#{closed.remote_id}")['status']
      assert_equal 1, (@remote.writes.count { |verb, type, *| verb == :post && type == 'ITILSolution' })
      followups = @remote.writes.select { |verb, type, *| verb == :post && type == 'ITILFollowup' }
      assert_includes followups.last.last.fetch('content'), 'Synthetic problem resolved'
      assert_equal false, followups.last.last.fetch('content').include?('Synthetic support request')
    end
  end

  def test_direct_resolver_solves_and_replays_without_creating_another_ticket
    incoming('Synthetic direct request')
    @conversation.update!(status: :open)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic direct request',
               intent: 'resolve', solution: 'Synthetic solution' }
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(params)
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_equal 'confirmed', attendance.reload.state, attendance.error_code
      assert_equal 5, @remote.rows.fetch("Ticket/#{attendance.remote_id}")['status']
      assert_equal 1, ticket_creations.size
      replay = JrcServiceDesk::BranefResolution::Request.new(@conversation.reload, @member).submit(params)
      assert_equal attendance.id, replay.id
    end
  end

  def test_pending_or_uncertain_open_cannot_be_overwritten_by_resolver
    incoming('Synthetic uncertain request')
    @conversation.update!(status: :open)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan' }
    attendance = request.submit(params)
    assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(params.merge(intent: 'resolve')) }
    attendance.update!(state: 'needs_attention')
    assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(params.merge(intent: 'resolve')) }
    assert @conversation.reload.snoozed?
  end

  def test_both_actions_require_a_category_and_unknown_intents_are_rejected
    incoming('Synthetic unclassified request')
    @conversation.update!(status: :open)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, subject: 'Synthetic request' }
    %w[plan resolve unknown].each do |intent|
      assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(params.merge(intent: intent)) }
    end
    assert @conversation.reload.open?
    assert_empty ticket_creations
  end

  def test_missing_remote_solution_confirmation_does_not_repeat_the_ticket
    incoming('Synthetic solution confirmation request')
    @conversation.update!(status: :open)
    @remote.skip_solution_status = true
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'resolve' }
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(params)
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_equal 'needs_attention', attendance.reload.state
      assert_equal 1, ticket_creations.size
    end
  end

  def test_preview_supplies_structured_category_choices_without_changing_route_indices
    incoming('Synthetic category request')
    preview = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).preview
    choice = preview[:routes].first
    assert_equal 0, choice[:index]
    route = @delivery_configuration.mappings.fetch('routes').first
    assert_equal route.fetch('entity_id'), choice.fetch(:entity_id)
    assert_equal route.slice('priority'), choice.slice(:priority).stringify_keys.compact
    assert_equal 'example', choice.dig(:selectors, 'system')
    assert choice.dig(:facets, 'system').present?
    assert choice.dig(:facets, 'location').present?
    assert choice.dig(:facets, 'reason').present?
  end
end
# rubocop:enable Metrics/AbcSize, Metrics/MethodLength
