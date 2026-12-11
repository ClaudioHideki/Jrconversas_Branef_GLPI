# frozen_string_literal: true

# Resume a durable, already-written planned creation after read-only reconciliation.
# The original operator, request, fingerprint and protocol remain unchanged.
class JrcServiceDesk::BranefResolution::WrittenRecovery
  def self.applicable?(attendance)
    attendance.state == 'needs_attention' && attendance.error_code == 'write_not_confirmed' &&
      attendance.closed_at.nil? && attendance.resolution['intent'] == 'plan'
  end

  def initialize(attendance, identity)
    @attendance = attendance
    @identity = identity
  end

  def call!
    access = JrcServiceDesk::BranefResolution::Permission.access!(@identity)
    authorize!(access)
    command = creation_command!(access)
    JrcServiceDesk::Glpi::Reconcile.new.call(access: access, command: command)
    resume!(command)
    @attendance
  end

  private

  def authorize!(access)
    allowed = JrcServiceDesk::BranefAttendance.enabled?(@attendance.conversation) &&
              @attendance.account_user_id == access.context.account_user.id
    raise Pundit::NotAuthorizedError unless allowed
  end

  def creation_command!(access)
    command = JrcServiceDesk::GlpiCommand.find_by(account_id: access.context.account.id, glpi_connection: access.connection,
                                                  account_user: @attendance.account_user, operation: 'ticket.create',
                                                  idempotency_key: "branef-resolution/#{@attendance.protocol}/plan/create")
    raise JrcServiceDesk::Glpi::Error.new('resolution_recovery_requires_reconciliation', 409) unless recoverable?(command)

    command
  end

  def recoverable?(command)
    command&.remote_id.to_i.positive? && %w[indeterminate succeeded].include?(command.state) &&
      [nil, command.remote_id].include?(@attendance.remote_id)
  end

  def resume!(command)
    receipt = { 'command_id' => command.id, 'remote_id' => command.remote_id, 'checked_at' => Time.current.iso8601(6) }
    @attendance.update!(state: 'queued', error_code: nil, resolution: @attendance.resolution.merge('reconciliation' => receipt))
    @attendance.conversation.update!(status: :snoozed, snoozed_until: nil)
  end
end
