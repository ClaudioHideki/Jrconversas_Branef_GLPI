# frozen_string_literal: true

class JrcServiceDesk::Intake::ResolvedMenuReentry
  CONTROL_FIELDS = %w[assignee_id team_id assignee_agent_bot_id jrc_effect_control_revision].freeze

  def self.capture(conversation, attendance)
    return unless JrcServiceDesk::Intake::NativeEntryProtocol.selected?(conversation) || menu_selected?(conversation)

    # A separate read sees the status trigger's revision and keeps the original conversation's commit callbacks intact.
    control = Conversation.where(id: conversation.id).pick(*CONTROL_FIELDS)
    attendance.resolution = attendance.resolution.merge('closed_control' => CONTROL_FIELDS.zip(control).to_h)
  end

  # The caller supplies the latest cycle. This is a read-only hint for the
  # Broker. Recheck the control revision when the incoming message arrives.
  def self.available?(conversation, attendance)
    return false if attendance && !closed_cycle?(conversation, attendance)
    return false unless resolved_menu?(conversation)

    control = attendance&.resolution&.fetch('closed_control', nil)
    control == conversation.slice(*CONTROL_FIELDS) || JrcServiceDesk::Intake::MenuClosureReview.available?(conversation, attendance)
  end

  def self.resolved_menu?(conversation)
    conversation.resolved? && !conversation.muted? && !conversation.assignee_agent_bot_id && menu_selected?(conversation)
  end

  def self.closed_cycle?(conversation, attendance)
    attendance&.closed_at && attendance.conversation_id == conversation.id
  end
  private_class_method :closed_cycle?

  def self.menu_selected?(conversation)
    JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation) &&
      JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation)
  end

  def self.permitted?(conversation, attendance)
    previous = conversation.branef_attendances.where.not(closed_at: nil).where('id < ?', attendance.id).order(id: :desc).first
    return true if previous && previous.resolution['closed_control'] == conversation.slice(*CONTROL_FIELDS)
    return true if JrcServiceDesk::Intake::MenuClosureReview.available?(conversation, previous)
    return false unless previous

    !previous.resolution['closed_control'] && conversation.assignee_id.nil? && conversation.team_id.nil?
  end
end
