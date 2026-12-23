# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::TicketCycle
  Reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
  KEY = 'ticket_open_control'

  def self.snooze(conversation, attendance)
    conversation.update!(status: :snoozed, snoozed_until: nil)
    return unless Reentry.menu_selected?(conversation)

    control = conversation.reload.slice(*Reentry::CONTROL_FIELDS)
    attendance.resolution = attendance.resolution.merge(KEY => control)
  end

  def self.confirm(attendance, ticket_id)
    conversation = attendance.conversation
    conversation.with_lock do
      attendance.lock!
      return unless attendance.state == 'queued'

      attendance.update!(state: 'confirmed', remote_id: ticket_id, error_code: nil)
      finish(attendance, conversation)
    end
  end

  def self.finish(attendance, conversation)
    return unless waiting?(attendance, conversation)
    return if conversation.messages.where(private: false, message_type: %i[incoming outgoing])
                          .where('id > ?', attendance.last_message_id).exists?

    attendance.update!(closed_at: Time.current, resolution: attendance.resolution.merge('ticket_continues' => true))
    conversation.finish_reopened_branef!
    Reentry.capture(conversation, attendance)
    attendance.save!
  end

  def self.waiting?(attendance, conversation)
    attendance.resolution['intent'] == 'plan' && attendance.closed_at.nil? && attendance.last_message_id &&
      attendance.remote_id.present? && conversation.snoozed? && Reentry.menu_selected?(conversation) &&
      attendance.resolution[KEY] == conversation.slice(*Reentry::CONTROL_FIELDS)
  end
end
