# frozen_string_literal: true

module BranefTicketCycleCases
  def test_n3_receipt_and_canary_whatsapp_notice_keep_closed_reentry_and_enqueue_once
    incoming('Synthetic N3 test')
    @conversation.update!(status: :open, assignee: @user)
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = '21'
    scope = ENV['BRANEF_N3_WHATSAPP_TEST_SCOPE']
    ENV['BRANEF_N3_WHATSAPP_TEST_SCOPE'] = [@account.id, @inbox.id, @conversation.contact_id].join('/')
    @inbox.channel.update!(webhook_url: 'https://broker.example.org/callback')
    @remote.rows['Group/21'] = @remote.rows.fetch('Group/20').merge('id' => 21)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic N3 test',
               protocol: request.preview.fetch(:protocol), requester_email: 'client@example.org', intent: 'plan' }
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      reentry.stub(:menu_selected?, true) do
        attendance = request.submit(params)
        JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id)
        assert reentry.available?(@conversation.reload, attendance.reload)
        @remote.rows.fetch("Ticket/#{attendance.remote_id}")['status'] = 5
        simulate_solution(attendance)
        delivery = attendance.reload.resolution.fetch('n3_whatsapp')
        message = @conversation.messages.find(delivery.fetch('message_id'))
        assert_equal false, message.private?
        assert_equal 15, message.additional_attributes.dig('jrc_branef_n3_notice', 'solution_id')
        assert_equal 1, @conversation.messages.outgoing.where(private: false).count
        assert_equal delivery.fetch('obligation_id'), JrcBrokerWebhookObligation.find_by!(message: message).id
        assert reentry.available?(@conversation.reload, attendance)
      end
    end
  ensure
    ENV['BRANEF_N3_WHATSAPP_TEST_SCOPE'] = scope
    ENV.delete('BRANEF_GLPI_N3_GROUP_ID')
  end

  def test_only_confirmed_silent_import_is_ignored_when_reviewing_an_empty_cycle
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    id = SecureRandom.uuid
    data = { 'jrc_broker_historical' => true, 'jrc_history_request_hash' => 'a' * 64, 'jrc_broker_message_id' => id }
    message = Message.new(source_id: "jrc-history:#{SecureRandom.uuid}:#{id}", content_attributes: data)
    assert request.send(:silent_history?, message)
    message.source_id = nil
    assert_equal false, request.send(:silent_history?, message)
  end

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
        assert previous.protocol != current.protocol
        status = @conversation.reload.status
        ticket['status'] = 5
        simulate_solution(previous)
        assert previous.reload.resolution['n3_return']
        assert_equal 1, @conversation.messages.where(private: true).where('content LIKE ?', '%Synthetic N3 solution%').count
        assert_equal current.id, @conversation.branef_attendances.open.sole.id
        assert_equal status, @conversation.reload.status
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
        assert_equal false, @conversation.reload.resolved?
      end
    end
  end
end
