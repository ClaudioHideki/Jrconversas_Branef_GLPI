# frozen_string_literal: true

# Keep the complete two-action journey in one example so its single ticket and protocol are asserted together.
# rubocop:disable Metrics/AbcSize, Metrics/MethodLength

require_relative 'branef_resolution_integration'

class BranefTicketActionsIntegrationTest < BranefResolutionIntegrationTest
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
    assert_equal 'example', choice.dig(:selectors, 'system')
    assert choice.dig(:facets, 'system').present?
    assert choice.dig(:facets, 'location').present?
    assert choice.dig(:facets, 'reason').present?
  end
end
# rubocop:enable Metrics/AbcSize, Metrics/MethodLength
