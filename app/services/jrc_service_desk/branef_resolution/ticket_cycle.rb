# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::TicketCycle
  Reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
  KEY = 'ticket_open_control'

  # A GLPI link may be recorded after the customer starts a new menu.
  def self.current_records(intake, links, attendance, first)
    history = attendance.conversation.branef_attendances.where('id < ?', attendance.id)
    prior = intake.where("source_context->>'attendance_id' IN (?)", history.select('id::text'))
    table = JrcServiceDesk::GlpiReference.table_name
    current = links.where(created_at: first..).where.not(table => { remote_id: history.where.not(remote_id: nil).select(:remote_id) })
    current = current.where.not(table => { remote_id: prior.where.not(remote_id: nil).select(:remote_id) })
    [intake.where(created_at: first..).where.not(id: prior.select(:id)), current]
  end

  def self.submit(conversation, attendance)
    snooze(conversation, attendance)
    attendance.save! if attendance.changed?
  end

  def self.snooze(conversation, attendance)
    if attendance.resolution['n3_group_id'] && Reentry.menu_selected?(conversation)
      finish_local(attendance, conversation)
      return
    end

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

    finish_local(attendance, conversation)
  end

  def self.finish_local(attendance, conversation)
    attendance.assign_attributes(closed_at: Time.current, resolution: attendance.resolution.merge('ticket_continues' => true))
    conversation.finish_reopened_branef!(attendance)
  end
  private_class_method :finish_local

  def self.waiting?(attendance, conversation)
    attendance.resolution['intent'] == 'plan' && attendance.closed_at.nil? && attendance.last_message_id &&
      attendance.remote_id.present? && conversation.snoozed? && Reentry.menu_selected?(conversation) &&
      attendance.resolution[KEY] == conversation.slice(*Reentry::CONTROL_FIELDS)
  end
end
