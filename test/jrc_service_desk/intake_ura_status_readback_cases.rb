# frozen_string_literal: true

require_relative 'intake_ura_assignment_fixture'

module IntakeUraStatusReadbackCases
  include IntakeUraAssignmentFixture

  def test_menu_recovery_confirms_a_new_ticket_automatically_assigned_by_glpi
    with_assigned_ura_source do |attendance, demand|
      assert_confirmed_delivery(attendance, demand)
      assert_equal 5, @remote.rows.fetch("Ticket/#{demand.remote_id}").fetch('status')
      assert_equal 0, @remote.rows.fetch("Ticket/#{demand.remote_id}")['itilcategories_id'].to_i
      transition = creation_for(demand).result.fetch('source_status_transition')
      assert_equal 1, transition.fetch('requested_status')
      assert_equal 2, transition.fetch('applied_status')
      assert_equal [20], transition.fetch('assigned_group_ids')
    end
  end

  def test_menu_recovery_does_not_confirm_assigned_status_without_a_source_assignment
    with_assigned_ura_source(group: nil) do |_attendance, demand|
      repeat_delivery(demand)
      assert_equal 'indeterminate', demand.reload.state
      assert_equal 'write_not_confirmed', demand.error_code
      assert @conversation.reload.pending?
      assert_single_post('Ticket')
      assert_equal(0, @remote.writes.count { |verb, type, *_| verb == :post && type == 'ITILSolution' })
    end
  end

  def test_menu_recovery_does_not_ignore_another_source_status
    assert_assigned_source_rejected(status: 4)
  end

  def test_menu_recovery_does_not_ignore_a_changed_source_priority
    assert_assigned_source_rejected(priority: 3)
  end

  def test_menu_recovery_does_not_confirm_source_assignment_outside_the_selected_pilot
    with_assigned_ura_source(group: nil) do |_attendance, demand|
      repeat_delivery(demand)
      command = creation_for(demand)
      restore_source_assignment(command)
      outside_assignment_pilot do
        JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
          access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
          error = assert_raises(JrcServiceDesk::Glpi::Error) { JrcServiceDesk::Glpi::Reconcile.new.call(access: access, command: command) }
          assert_equal 'write_not_confirmed', error.code
        end
      end
      assert_single_post('Ticket')
    end
  end

  def assert_assigned_source_rejected(**change)
    with_assigned_ura_source(**change) do |_attendance, demand|
      repeat_delivery(demand)
      assert_equal 'indeterminate', demand.reload.state
      assert_equal 'write_not_confirmed', demand.error_code
      assert @conversation.reload.pending?
    end
  end
end
