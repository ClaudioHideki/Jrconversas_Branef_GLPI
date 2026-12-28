# frozen_string_literal: true

module JrcServiceDesk::Intake::UraMenuTurns
  CLOSED_NOTICE = 'Estamos fora do horário de atendimento. Atendemos de segunda a quinta, das 9h às 17h, ' \
                  'e sexta, das 9h às 16h (horário de Brasília). Envie uma nova mensagem durante o expediente.'

  private

  def observe_turn(message, user, token)
    return unless @wait && original_actor?(user, token)

    if @wait['state'] == 'admitted'
      begin_next_cycle(message, user, token)
    elsif awaiting_first_prompt?(message)
      update('entry', 'last_incoming_id' => message.id)
    elsif subsequent_input?(message)
      record_choice(message)
    elsif prompt_from_service?(message, user)
      capture_prompt(message)
    end
  end

  def record_choice(message)
    path = @wait.fetch('navigation', {})
    if @wait['state'] == 'armed'
      menu = @conversation.messages.outgoing.where(id: @wait['menu_id']).pick(:content)
      path = JrcServiceDesk::Intake::UraSelection.select(path, menu.to_s, message.content.to_s.strip)
    end
    update('cancelled', 'revision' => @conversation.jrc_effect_control_revision, 'last_incoming_id' => message.id, 'navigation' => path)
  end

  def begin_next_cycle(message, user, token)
    return unless new_customer_input?(message) && continuing_episode? && @attendance.state == 'open'

    next_cycle = JrcServiceDesk::Intake::UraCycleBoundary.split(@attendance, message, @wait)
    return unless next_cycle

    @attendance = next_cycle
    capture_entry(user, token)
  end

  def prompt_from_service?(message, user)
    %w[entry cancelled armed].include?(@wait['state']) && message.outgoing? && message.sender == user
  end

  # Several customer messages can arrive before the first prompt is mirrored.
  # Advance only the input watermark. The menu itself starts the deadline.
  def awaiting_first_prompt?(message)
    %w[entry outside_hours].include?(@wait['state']) && new_customer_input?(message) && same_prompt_owner? &&
      selected_menu? && @conversation.jrc_effect_control_revision == @wait.fetch('revision')
  end

  def subsequent_input?(message)
    %w[armed cancelled].include?(@wait['state']) && @wait['menu_id'] && continuing_episode? && new_customer_input?(message)
  end

  def new_customer_input?(message)
    message.incoming? && message.sender == @conversation.contact &&
      message.id > last_incoming_id && !self.class.survey_or_non_live?(message)
  end

  def continuing_episode?
    # Local control revisions advance on operator output or ownership changes.
    # Customer input advances the incoming message watermark instead.
    selected_menu? && same_prompt_owner? && @conversation.pending? &&
      @conversation.jrc_effect_control_revision == @wait.fetch('revision')
  end

  def capture_prompt(message)
    text = message.content.to_s
    menu = menu_prompt?(text)
    reason = prompt_blocker(menu)
    return record_blocked_menu(message, reason) if menu && reason
    return if reason

    @wait = @wait.merge('revision' => @conversation.jrc_effect_control_revision,
                        'origin' => @wait.fetch('origin').merge('conversation_status' => @conversation.status))
    return update('outside_hours') if absence_notice?(text)
    return admit_faq if faq_closure?(text.strip)
    return update(@wait.fetch('state')) unless menu

    update('armed', 'menu_id' => message.id, 'deadline' => 10.minutes.from_now.iso8601(6))
  end

  def absence_notice?(text)
    normalized = text.gsub("\r\n", "\n").strip
    normalized == CLOSED_NOTICE || JrcServiceDesk::Intake::UraHours::NOTICES.value?(normalized)
  end

  def menu_prompt?(text)
    return true if JrcServiceDesk::Intake::UraPrompt.initial?(text, @wait.fetch('menu_sha256'))
    return false unless @wait['menu_id']

    JrcServiceDesk::Intake::UraPrompt.followup?(text.strip)
  end

  def faq_closure?(text)
    return false unless @wait['state'] == 'cancelled' && JrcServiceDesk::Intake::UraPrompt::FAQ_CLOSURES.key?(text)

    prompt = @conversation.messages.outgoing.find_by(id: @wait['menu_id'])
    input = @conversation.messages.incoming.find_by(id: last_incoming_id)
    JrcServiceDesk::Intake::UraPrompt.faq_closure?(text, prompt&.content.to_s, input&.content.to_s)
  end

  def admit_faq
    config = configuration
    return update('faq_category_pending') unless classification_ready?(config)

    create_demand(config, disposition: 'faq')
  end
end
