# frozen_string_literal: true

class JrcServiceDesk::BranefN3ReturnJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(id = nil)
    return unless ENV['BRANEF_GLPI_N3_GROUP_ID'].present?
    return enqueue_pending unless id

    attendance = pending.find_by(id: id)
    return unless attendance

    JrcServiceDesk::BranefResolution::N3Return.new(attendance).call
  end

  private

  def pending
    JrcServiceDesk::BranefAttendance.open.joins(:conversation).where(state: 'confirmed')
      .where(conversations: { account_id: ENV.fetch('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'),
                              inbox_id: JrcServiceDesk::BranefAttendance.inbox_ids })
      .where.not(remote_id: nil)
      .where("resolution ->> 'intent' = 'plan' AND resolution ->> 'n3_group_id' = ? AND resolution ->> 'n3_return' IS NULL",
             ENV.fetch('BRANEF_GLPI_N3_GROUP_ID'))
  end

  def enqueue_pending
    pending.find_each { |attendance| self.class.perform_later(attendance.id) }
  end
end
