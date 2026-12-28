# frozen_string_literal: true

require_relative 'intake_ura_selection_cases'

module IntakeUraBoundaryCases
  include IntakeUraSelectionCases

  def test_new_customer_input_during_faq_delivery_has_its_own_protocol
    configure_bot_queue
    previous = close_synthetic_faq
    demand = inactivity_demands.sole
    mirror('incoming', 'Novo assunto')
    current = @conversation.branef_attendances.open.sole
    assert previous.id != current.id
    assert_equal @conversation.messages.incoming.maximum(:id), current.first_message_id
    mirror('outgoing', self.class::MENU)
    repeat_delivery(demand)
    assert_separate_results(previous, current, demand)
    assert_no_previous_ticket(current)
    assert_single_post('Ticket')
    assert_single_post('ITILSolution')
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def test_human_resolution_during_faq_delivery_surveys_only_the_new_protocol_once
    configure_bot_queue
    close_synthetic_faq
    demand = inactivity_demands.sole
    mirror('incoming', 'Outro assunto')
    current = @conversation.branef_attendances.open.sole
    repeat_delivery(demand)
    assert_equal 'confirmed', demand.reload.state
    @inbox.update!(csat_survey_enabled: true, csat_config: { 'message' => 'Synthetic survey' })
    resolve_next_human_attendance
    assert_single_survey(current)
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def assert_single_survey(current)
    event = Events::Base.new('conversation.status_changed', Time.current, conversation: @conversation.reload)
    2.times { CsatSurveyListener.instance.conversation_status_changed(event) }
    invitation = @conversation.messages.where(content_type: :input_csat).sole
    assert_equal current.protocol, invitation.content_attributes.fetch('branef_protocol')
  end

  def resolve_next_human_attendance
    @conversation.reload.update!(status: :open, assignee: @user)
    @configuration.update!(current: false)
    @delivery_configuration.update!(current: true)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    request.close(configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Segundo assunto')
    assert @conversation.reload.resolved?
  end

  def test_standard_menu_closes_pgcp_with_readable_title
    attendance = close_synthetic_faq
    demand = inactivity_demands.sole
    text = JrcServiceDesk::Intake::UraPrompt.ticket_text(demand, 'Orientação')
    assert_equal "[#{attendance.protocol}] Atendimento pela URA", text.fetch('name')
  end

  def close_synthetic_faq
    attendance = begin_menu
    mirror('incoming', '1')
    mirror('outgoing', standard_menu)
    mirror('incoming', '3')
    mirror('outgoing', 'Agradecemos seu contato e até mais! 🥰')
    attendance
  end

  def assert_separate_results(previous, current, demand)
    assert_equal 'confirmed', demand.reload.state, demand.error_code
    assert_equal demand.remote_id, previous.reload.remote_id
    assert_equal 'armed', current.reload.resolution.dig('ura_wait', 'state')
    assert_equal current.id, @conversation.branef_attendances.open.sole.id
    assert @conversation.reload.pending?
    assert_nil current.remote_id
    assert_equal false, JrcServiceDesk::Intake::Notification.owns_conversation?(@conversation)
  end

  def assert_no_previous_ticket(current)
    links = JrcServiceDesk::GlpiReferenceLink.where(conversation: @conversation).joins(:glpi_reference)
    demands = JrcServiceDesk::IntakeDemand.where(conversation: @conversation)
    assert_equal 1, links.count
    active, visible = JrcServiceDesk::BranefResolution::TicketCycle.current_records(demands, links, current, 1.day.ago)
    # The fixture also creates a standalone, unlinked request. Only the prior cycle is excluded.
    assert_equal [@demand.id], active.ids
    assert_empty visible.to_a
  end
end
