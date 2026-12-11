# frozen_string_literal: true

# Guidance is useful after a selection/handoff, not while the authenticated URA owns the first prompt.
class JrcServiceDesk::Intake::UraMenuAssistance
  def self.defer?(message)
    conversation = message.conversation
    return false unless JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation)
    return false unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation)
    return false unless JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(conversation)
    return false unless current_input?(message)

    attendance = conversation.branef_attendances.open.find_by(first_message_id: message.id)
    %w[entry armed category_pending].include?(attendance&.resolution&.dig('ura_wait', 'state'))
  end

  def self.current_input?(message)
    conversation = message.conversation
    !conversation.assignee_agent_bot_id && conversation.messages.incoming.maximum(:id) == message.id
  end
end
