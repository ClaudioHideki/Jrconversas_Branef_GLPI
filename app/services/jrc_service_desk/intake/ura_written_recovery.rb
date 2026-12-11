# frozen_string_literal: true

# Read-only reconciliation of one acknowledged robot creation. The original
# command and episode remain durable; only the existing delivery is requeued.
class JrcServiceDesk::Intake::UraWrittenRecovery
  def initialize(demand, protocol:, command_id:, remote_id:)
    @demand = demand
    @protocol = protocol
    @command_id = JrcServiceDesk::Input.id(command_id)
    @remote_id = JrcServiceDesk::Input.id(remote_id)
  end

  def call!
    @demand.with_lock do
      @attendance = @demand.conversation.branef_attendances.find(@demand.source_context.fetch('attendance_id'))
      @command = creation_command!
      verify_identity!
      access = authorized_access!
      next @demand if replay?

      verify_uncertain!
      JrcServiceDesk::Glpi::Reconcile.new.call(access: access, command: @command)
      resume!
      @demand
    end
  end

  private

  def creation_command!
    JrcServiceDesk::GlpiCommand.find_by!(
      id: @command_id, account_id: @demand.account_id, account_user_id: @demand.account_user_id,
      glpi_connection_id: @demand.source_context.fetch('connection_id'), operation: 'ticket.create',
      idempotency_key: "intake/#{@demand.episode_key}/ticket"
    )
  end

  def verify_identity!
    raise ArgumentError, 'ura_recovery_identity_changed' unless matching_protocol? && matching_episode? && matching_remote?
  end

  def matching_protocol?
    @demand.source_context['ura_inactivity'] == true && @demand.source_context['branef_protocol'] == @protocol &&
      @attendance.protocol == @protocol && @attendance.closed_at.nil? && @attendance.state == 'open'
  end

  def matching_episode?
    wait = @attendance.resolution['ura_wait']
    wait && wait['state'] == 'admitted' && wait['demand_id'] == @demand.id && wait['episode_key'] == @demand.episode_key
  end

  def matching_remote?
    @command.remote_id == @remote_id && [nil, @remote_id].include?(@demand.remote_id)
  end

  def authorized_access!
    destination = @demand.source_context.slice('connection_id', 'connection_version').merge('entity_id' => @command.entity_id)
    JrcServiceDesk::Intake::UraInactivityAccess.new(@demand, destination).authorize!
  end

  def verify_uncertain!
    valid = @demand.state == 'indeterminate' && @demand.error_code == 'write_not_confirmed' &&
            @command.state == 'indeterminate' && @command.error_code == 'write_not_confirmed'
    raise JrcServiceDesk::Glpi::Error.new('ura_recovery_requires_reconciliation', 409) unless valid
  end

  def replay?
    receipt = @demand.delivery_receipts['creation_reconciliation']
    @demand.state == 'queued' && @command.state == 'succeeded' && receipt &&
      receipt['command_id'] == @command.id && receipt['remote_id'] == @remote_id
  end

  def resume!
    @command.reload
    raise JrcServiceDesk::Glpi::Error, 'write_not_confirmed' unless @command.state == 'succeeded' && @command.result['verified'] == true

    receipt = { 'command_id' => @command.id, 'remote_id' => @remote_id, 'checked_at' => Time.current.iso8601(6),
                'previous_state' => 'indeterminate', 'previous_error' => 'write_not_confirmed' }
    @demand.update!(state: 'queued', remote_id: @remote_id, error_code: nil,
                    delivery_receipts: @demand.delivery_receipts.merge('creation_reconciliation' => receipt))
  end
end
