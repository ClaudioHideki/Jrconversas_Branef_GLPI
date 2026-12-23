# frozen_string_literal: true

require_relative 'intake_ura_default_queue_cases'

module IntakeUraBotQueueCases
  include IntakeUraDefaultQueueCases

  def test_bot_queue_receives_a_solved_inactivity_without_counting_it_as_a_customer_resolution
    configure_bot_queue
    attendance = begin_menu
    travel(11.minutes) { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    demand = inactivity_demands.sole
    assert_confirmed_delivery(attendance, demand)
    assert_equal 'inactive', bot_report_row(attendance)[:outcome]
    assert_bot_destination(demand, attendance)
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def test_unverified_bot_destination_blocks_creation
    configure_bot_queue
    @remote.rows.fetch('Group/20')['name'] = 'Suporte'
    demand = admit
    repeat_delivery(demand)
    assert_equal 'ura_bot_group_invalid', demand.reload.error_code
    assert_nil demand.remote_id
    assert_equal false, @conversation.reload.resolved?
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def test_closed_hours_notice_does_not_arm_a_deadline_and_next_menu_can_start
    mirror('incoming', 'Entrada fora de hora')
    mirror('outgoing', JrcServiceDesk::Intake::UraMenuTurns::CLOSED_NOTICE)
    attendance = @conversation.branef_attendances.open.sole
    assert_equal 'outside_hours', bot_report_row(attendance)[:outcome]
    travel(11.minutes) { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    assert_empty inactivity_demands
    mirror('incoming', 'Retorno durante o expediente')
    mirror('outgoing', 'Saudação do serviço')
    mirror('outgoing', self.class::MENU)
    assert_equal 'waiting', bot_report_row(attendance.reload)[:outcome]
  end

  private

  def configure_bot_queue
    @previous_bot = ENV.fetch('BRANEF_GLPI_BOT_GROUP_ID', nil)
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = '20'
    @remote.rows.fetch('Group/20')['name'] = 'BOT'
  end

  def assert_bot_destination(demand, attendance)
    ticket = @remote.rows.fetch("Ticket/#{demand.remote_id}")
    assert_equal 20, ticket.fetch('_groups_id_assign')
    assert_equal 5, ticket.fetch('status')
    assert_equal true, bot_report_row(attendance)[:bot_assignment_verified]
  end
end
