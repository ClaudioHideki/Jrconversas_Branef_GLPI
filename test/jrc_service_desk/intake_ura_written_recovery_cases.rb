# frozen_string_literal: true

require_relative 'intake_ura_assignment_fixture'

module IntakeUraWrittenRecoveryCases
  include IntakeUraAssignmentFixture

  def test_menu_recovery_reconciles_an_already_written_creation_without_another_post
    with_assigned_ura_source(group: nil) do |attendance, demand|
      repeat_delivery(demand)
      assert_equal 'indeterminate', demand.reload.state
      command = creation_for(demand)
      restore_source_assignment(command)
      2.times { recover_ura_creation(demand, attendance, command) }
      assert_equal 'queued', demand.reload.state
      assert_equal 'succeeded', command.reload.state
      assert_single_post('Ticket')
      assert_confirmed_delivery(attendance, demand)
      assert_equal command.remote_id, demand.remote_id
    end
  end

  def test_menu_recovery_cannot_resume_a_written_creation_after_human_takeover
    with_assigned_ura_source(group: nil) do |attendance, demand|
      repeat_delivery(demand)
      command = creation_for(demand)
      restore_source_assignment(command)
      @conversation.update!(status: :open, assignee: @user)
      assert_raises(Pundit::NotAuthorizedError) { recover_ura_creation(demand, attendance, command) }
      assert_equal 'indeterminate', demand.reload.state
      assert_single_post('Ticket')
    end
  end

  def test_menu_recovery_requires_the_exact_already_written_remote_ticket
    with_assigned_ura_source(group: nil) do |attendance, demand|
      repeat_delivery(demand)
      command = creation_for(demand)
      restore_source_assignment(command)
      assert_raises(ArgumentError) { recover_ura_creation(demand, attendance, command, remote_id: command.remote_id + 1) }
      assert_equal 'indeterminate', demand.reload.state
      assert_single_post('Ticket')
    end
  end
end
