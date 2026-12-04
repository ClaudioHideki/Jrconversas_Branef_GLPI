# frozen_string_literal: true

class JrcServiceDesk::Intake::ResolvedMenuReentry
  CONTROL_FIELDS = %w[assignee_id team_id assignee_agent_bot_id jrc_effect_control_revision].freeze

  def self.capture(conversation, attendance)
    unless JrcServiceDesk::Intake::NativeEntryProtocol.selected?(conversation)
      return unless JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation)
      return unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation)
    end

    # A separate read sees the status trigger's revision and keeps the original conversation's commit callbacks intact.
    control = Conversation.where(id: conversation.id).pick(*CONTROL_FIELDS)
    attendance.resolution = attendance.resolution.merge('closed_control' => CONTROL_FIELDS.zip(control).to_h)
  end

  def self.permitted?(conversation, attendance)
    previous = conversation.branef_attendances.where.not(closed_at: nil).where('id < ?', attendance.id).order(id: :desc).first
    return false unless previous

    control = previous.resolution['closed_control']
    return conversation.assignee_id.nil? && conversation.team_id.nil? unless control

    control == conversation.slice(*CONTROL_FIELDS)
  end
end
