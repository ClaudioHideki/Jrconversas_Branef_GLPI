# frozen_string_literal: true

class IntakeUraMenuClockIntegrationTest
  def test_explicit_uncategorized_clock_waits_full_deadline_and_creates_once
    authorize_uncategorized_inactivity
    attendance = begin_menu
    deadline = scheduled_deadline(attendance)
    assert_no_delivery_before_uncategorized_deadline(deadline)
    travel_to(deadline, with_usec: true) do
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      assert_confirmed_delivery(attendance, inactivity_demands.sole)
      assert_uncategorized_robot_ticket(@remote.rows.fetch("Ticket/#{inactivity_demands.sole.remote_id}"))
      content = @remote.rows.fetch("Ticket/#{inactivity_demands.sole.remote_id}").fetch('content')
      assert_includes content, MENU
      assert_includes content, 'Automação'
    end
  end

  def assert_no_delivery_before_uncategorized_deadline(deadline)
    travel_to(deadline - 1.second, with_usec: true) do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(@conversation.branef_attendances.open.sole.id)
      assert_empty inactivity_demands
    end
  end

  def assert_uncategorized_robot_ticket(ticket)
    assert_equal 0, ticket['itilcategories_id'].to_i
    assert_equal 5, ticket.fetch('status')
  end
end
