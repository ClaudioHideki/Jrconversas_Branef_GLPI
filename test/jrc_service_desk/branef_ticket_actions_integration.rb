# frozen_string_literal: true

require_relative 'branef_resolution_integration'

class BranefTicketActionsIntegrationTest < BranefResolutionIntegrationTest
  def test_open_ticket_keeps_chat_open_and_resolver_solves_the_same_ticket
    incoming('Synthetic support request')
    @conversation.update!(status: :open, assignee: @user)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic access request' }
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      first = request.submit(params.merge(intent: 'plan'))
      assert @conversation.reload.open?
      assert_nil first.closed_at
      JrcServiceDesk::BranefResolutionJob.perform_now(first.id)
      assert_equal 'confirmed', first.reload.state, first.error_code
      assert_equal 3, @remote.rows.fetch("Ticket/#{first.remote_id}")['status']
      request.submit(params.merge(intent: 'plan'))
      assert_equal 1, ticket_creations.size
      write_message(:outgoing, @user, 'Synthetic problem resolved')
      closed = request.submit(params.merge(intent: 'resolve', solution: 'Synthetic solution'))
      assert_equal first.id, closed.id
      assert @conversation.reload.resolved?
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(closed.id) }
      assert_equal 'confirmed', closed.reload.state, closed.error_code
      assert_equal first.remote_id, closed.remote_id
      assert_equal 1, ticket_creations.size
      assert_equal 5, @remote.rows.fetch("Ticket/#{closed.remote_id}")['status']
      assert_equal 1, @remote.writes.count { |verb, type, *| verb == :post && type == 'ITILSolution' }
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
    assert @conversation.reload.open?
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
