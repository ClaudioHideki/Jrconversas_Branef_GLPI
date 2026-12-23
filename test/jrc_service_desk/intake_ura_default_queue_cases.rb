# frozen_string_literal: true

require_relative 'intake_source_fixture'

module IntakeUraDefaultQueueCases
  class DefaultQueue < IntakeGlpiSource
    attr_accessor :staffed

    def write!(verb, type, id, input)
      result = super
      return result unless verb == :post && type == 'Ticket'

      ticket = result.fetch('id')
      row = rows.fetch("Ticket/#{ticket}")
      row.delete('_groups_id_assign')
      row.merge!('status' => 2, 'users_id_lastupdater' => 900, 'date_creation' => row.fetch('date_mod'))
      row['_users_id_assign'] = 77 if staffed
      rows['Group_Ticket/811'] = { 'id' => 811, 'tickets_id' => ticket, 'type' => 2, 'groups_id' => 1 }
      result
    end
  end

  def test_ura_moves_only_the_automatic_default_assignment_to_bot_before_solving
    use_default_queue
    attendance = begin_menu
    travel(11.minutes) { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    demand = inactivity_demands.sole
    assert_confirmed_delivery(attendance, demand)
    assert_equal [20], @remote.collection("Ticket/#{demand.remote_id}/Group_Ticket/").map { |g| g['groups_id'] }
    assert_equal %i[post delete], @remote.writes.select { |w| w[1] == 'Group_Ticket' }.map(&:first)
    assert_equal true, bot_report_row(attendance)[:bot_assignment_verified]
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def test_ura_keeps_an_assigned_technician_and_does_not_solve
    use_default_queue
    @remote.staffed = true
    attendance = begin_menu
    travel(11.minutes) { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    repeat_delivery(inactivity_demands.sole)
    assert_equal false, @conversation.reload.resolved?
    assert_equal ['Ticket'], @remote.writes.map { |w| w[1] }
    assert @remote.rows.key?('Group_Ticket/811')
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def test_closing_hour_on_last_input_disarms_inactivity_and_reentry_is_possible
    attendance = begin_menu
    mirror('incoming', '1')
    mirror('outgoing', JrcServiceDesk::Intake::UraHours::NOTICES.fetch('pgcp'))
    assert_equal 'outside_hours', bot_report_row(attendance.reload)[:outcome]
    travel(11.minutes) { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    assert_empty inactivity_demands
    mirror('incoming', 'Bom dia')
    mirror('outgoing', self.class::MENU)
    assert_equal 'waiting', bot_report_row(attendance.reload)[:outcome]
  end

  def test_all_hours_notice_has_every_form_once
    notices = JrcServiceDesk::Intake::UraHours::NOTICES
    assert_equal [2, 4, 5, 11, 14, 15, 16, 17, 18, 20, 21], notices.fetch('all').scan(/php\?id=(\d+)/).flatten.map(&:to_i).sort
    assert_equal 3, notices.fetch('sivisa_plus').scan(/https:/).size
    assert_equal 5, notices.fetch('sisvisa').scan(/https:/).size
    assert_equal 3, notices.fetch('pgcp').scan(/https:/).size
  end

  private

  def use_default_queue
    configure_bot_queue
    source = DefaultQueue.new
    source.rows.merge!(@remote.rows.deep_dup)
    source.rows['Group/1'] = source.rows.fetch('Group/20').merge('id' => 1, 'name' => 'Suporte N1/N2')
    @remote = source
  end
end
