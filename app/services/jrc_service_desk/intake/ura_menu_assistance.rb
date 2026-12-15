# frozen_string_literal: true

# Guidance is useful after handoff, not while the authenticated URA processes a turn.
class JrcServiceDesk::Intake::UraMenuAssistance
  def self.defer?(message)
    conversation = message.conversation
    return false unless JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation)
    return false unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation)
    return false unless JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(conversation)
    return false unless current_input?(message)

    tracked_menu?(message, conversation.branef_attendances.open.first)
  end

  def self.tracked_menu?(message, attendance)
    wait = attendance&.resolution&.dig('ura_wait')
    return false unless wait && wait.fetch('last_incoming_id', attendance.first_message_id) == message.id

    %w[entry armed cancelled category_pending].include?(wait['state'])
  end

  def self.current_input?(message)
    conversation = message.conversation
    !conversation.assignee_agent_bot_id && conversation.messages.incoming.maximum(:id) == message.id
  end
end
