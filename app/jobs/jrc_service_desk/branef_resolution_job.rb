# frozen_string_literal: true

class JrcServiceDesk::BranefResolutionJob < ApplicationJob
  queue_as :default
  discard_on ActiveRecord::RecordNotFound
  retry_on JrcServiceDesk::BranefResolution::IntakePending, wait: 10.seconds, attempts: 12 do |job, _error|
    JrcServiceDesk::BranefAttendance.where(id: job.arguments.first, state: 'queued')
                                    .update_all(state: 'needs_attention', error_code: 'intake_pending')
  end

  def perform(id)
    JrcServiceDesk::BranefAttendance.connection_pool.with_connection do |connection|
      key = Digest::SHA256.hexdigest("branef-resolution/#{Integer(id)}")[0, 15].to_i(16)
      connection.execute("SELECT pg_advisory_lock(#{key})")
      begin
        attendance = JrcServiceDesk::BranefAttendance.find(id)
        deliver(attendance) if attendance.state == 'queued'
      ensure
        connection.execute("SELECT pg_advisory_unlock(#{key})")
      end
    end
  end

  private

  def deliver(attendance)
    JrcServiceDesk::BranefResolution::Source.new(attendance).deliver!
  rescue Pundit::NotAuthorizedError
    attendance.update!(state: 'needs_attention', error_code: 'forbidden')
  rescue JrcServiceDesk::Glpi::Error => e
    attendance.update!(state: 'needs_attention', error_code: e.code)
  rescue ArgumentError, KeyError
    attendance.update!(state: 'needs_attention', error_code: 'invalid_resolution_mapping')
  end
end
