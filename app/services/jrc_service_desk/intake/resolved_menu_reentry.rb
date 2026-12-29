# frozen_string_literal: true

class JrcServiceDesk::Intake::ResolvedMenuReentry
  REVISION = 'jrc_effect_control_revision'
  CONTROL_FIELDS = ['assignee_id', 'team_id', 'assignee_agent_bot_id', REVISION].freeze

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

    closure_control_matches?(conversation, attendance) || JrcServiceDesk::Intake::MenuClosureReview.available?(conversation, attendance)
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
    return true if closure_control_matches?(conversation, previous, before_message_id: attendance.first_message_id)
    return true if JrcServiceDesk::Intake::MenuClosureReview.available?(conversation, previous)
    return false unless previous

    !previous.resolution['closed_control'] && conversation.assignee_id.nil? && conversation.team_id.nil?
  end

  def self.closure_control_matches?(conversation, attendance, before_message_id: nil)
    return false unless attendance

    current = conversation.slice(*CONTROL_FIELDS)
    closed = attendance.resolution['closed_control']
    return true if closed == current
    return false unless closed && closed.except(REVISION) == current.except(REVISION)
    return false unless closed[REVISION].is_a?(Integer)

    delta = current.fetch(REVISION) - closed.fetch(REVISION)
    delta.positive? && public_followups(conversation, attendance, closed, before_message_id) == delta
  end

  def self.public_followups(conversation, attendance, closed, before_message_id)
    agent_id = closed['assignee_id'] || attendance.account_user&.user_id
    return 0 unless agent_id

    # The message trigger advances the revision once for each User's outbound message.
    # Require evidence for every advance and keep private replies and assignment changes fenced.
    followups = conversation.messages.outgoing.where(
      account_id: conversation.account_id, inbox_id: conversation.inbox_id, private: false, sender_type: 'User', sender_id: agent_id
    ).where('created_at > ?', attendance.closed_at)
    followups = followups.where('id > ?', attendance.last_message_id) if attendance.last_message_id
    followups = followups.where('id < ?', before_message_id) if before_message_id
    followups.count
  end
  private_class_method :closure_control_matches?, :public_followups
end
