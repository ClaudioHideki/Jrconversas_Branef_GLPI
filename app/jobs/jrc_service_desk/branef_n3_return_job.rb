# frozen_string_literal: true

class JrcServiceDesk::BranefN3ReturnJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(id = nil)
    return unless ENV['BRANEF_GLPI_N3_GROUP_ID'].present?
    return enqueue_pending unless id

    attendance = pending.find_by(id: id)
    return unless attendance
    return JrcServiceDesk::BranefResolution::Source.new(attendance).reconcile_n3 if attendance.state == 'needs_attention'

    JrcServiceDesk::BranefResolution::N3Return.new(attendance).call
  end

  private

  def pending
    scoped = JrcServiceDesk::BranefAttendance.joins(:conversation).where(
      "jrc_sd_branef_attendances.state = 'confirmed' OR (jrc_sd_branef_attendances.state = 'needs_attention' AND error_code = 'n3_group_unconfirmed')"
    )
      .where("closed_at IS NULL OR (resolution ->> 'ticket_continues' = 'true' AND jrc_sd_branef_attendances.state = 'confirmed')")
      .where(conversations: { account_id: ENV.fetch('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'),
                              inbox_id: JrcServiceDesk::BranefAttendance.inbox_ids })
      .where.not(remote_id: nil)
      .where("COALESCE(resolution ->> 'n3_source_retry_at', '') <= ?", Time.current.utc.iso8601)
      .where("resolution ->> 'intent' = 'plan' AND resolution ->> 'n3_group_id' = ?", ENV.fetch('BRANEF_GLPI_N3_GROUP_ID'))
    unresolved = scoped.where("resolution ->> 'n3_return' IS NULL")
    return unresolved unless JrcServiceDesk::BranefResolution::N3WhatsappNotice.production_start

    deferred = scoped.where("resolution ->> 'n3_whatsapp_pending' = 'true'")
                     .where(conversations: { status: Conversation.statuses.fetch('resolved') })
                     .where(<<~SQL.squish)
                       NOT EXISTS (SELECT 1 FROM jrc_sd_branef_attendances active
                         WHERE active.conversation_id = conversations.id AND active.closed_at IS NULL)
                     SQL
    unresolved.or(deferred)
  end

  def enqueue_pending
    pending.find_each { |attendance| self.class.perform_later(attendance.id) }
  end
end
