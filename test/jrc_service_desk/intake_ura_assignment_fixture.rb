# frozen_string_literal: true

require_relative 'intake_ura_assignment_source'

module IntakeUraAssignmentFixture
  def with_assigned_ura_source(group: 20, status: 2, priority: nil)
    attendance, menu = legacy_nico_entry
    source = InactivityAssignedGroupSource.new
    source.rows.merge!(@remote.rows.deep_dup)
    source.assigned_group_id = group
    source.assigned_status = status
    source.assigned_priority = priority
    @remote = source
    travel 11.minutes do
      recover_menu(attendance, menu)
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      yield attendance, inactivity_demands.sole
    end
  end

  def creation_for(demand)
    JrcServiceDesk::GlpiCommand.find_by!(account: @account, idempotency_key: "intake/#{demand.episode_key}/ticket")
  end

  def restore_source_assignment(command)
    @remote.rows.fetch("Ticket/#{command.remote_id}")['_groups_id_assign'] = 20
  end

  def recover_ura_creation(demand, attendance, command, remote_id: command.remote_id)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      JrcServiceDesk::Intake::Delivery.new.recover_ura_write(
        demand: demand, protocol: attendance.protocol, command_id: command.id, remote_id: remote_id
      )
    end
  end

  def outside_assignment_pilot
    previous = ENV.fetch('BRANEF_URA_INACTIVITY_TEST_SCOPE', nil)
    ENV.delete('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    yield
  ensure
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = previous
  end
end
