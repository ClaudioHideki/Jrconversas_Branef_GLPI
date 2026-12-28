# frozen_string_literal: true

module IntakeUraProtocolCases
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
    assert_equal "[#{attendance.protocol}] Atendimento pela URA", title
    assert_equal @episode, demand.episode_key
  end
end
