# frozen_string_literal: true

require_relative 'intake_ura_menu_closure_cases'

module IntakeUraMenuFollowupCases
  include IntakeUraMenuClosureCases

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

  def test_bot_report_tracks_the_deadline_and_confirmed_inactivity
    attendance = begin_menu
    row = bot_report_row(attendance)
    assert_equal 'waiting', row[:outcome]
    assert_nil row[:ticket]
    assert_nil row[:resolution]
    travel_to(scheduled_deadline(attendance), with_usec: true) do
      assert_equal 'overdue', bot_report_row(attendance)[:outcome]
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_confirmed_delivery(attendance, inactivity_demands.sole)
      assert_equal 'inactive', bot_report_row(attendance)[:outcome]
      assert_equal attendance.remote_id, bot_report_row(attendance)[:ticket]
    end
  end

  def test_arbitrary_text_does_not_arm_initial_menu
    mirror('incoming', 'oi')
    mirror('outgoing', "Mensagem diferente\n#{self.class::MENU}")
    assert_equal 'entry', @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'state')
  end

  def test_every_form_step_and_retry_replaces_the_deadline
    attendance = begin_menu
    JrcServiceDesk::Intake::UraPrompt::FORM_PROMPTS.each_with_index do |prompt, index|
      previous = attendance.resolution.fetch('ura_wait')
      travel((index + 1).minutes) do
        mirror('incoming', 'Synthetic input')
        mirror('outgoing', prompt)
        assert_prompt_deadline(previous, attendance.reload.resolution.fetch('ura_wait'))
      end
    end
    deadline = Time.iso8601(attendance.resolution.dig('ura_wait', 'deadline'))
    travel_to(deadline, with_usec: true) { confirm_menu_delivery(attendance) }
  end

  def test_direct_email_rearms_and_expires_once
    attendance = begin_menu
    mirror('incoming', '2')
    mirror('outgoing', 'Qual é o seu e-mail para retorno sobre o atendimento?')
    wait = attendance.reload.resolution.fetch('ura_wait')
    assert_equal 'armed', wait.fetch('state')
    travel_to(Time.iso8601(wait.fetch('deadline')), with_usec: true) { confirm_menu_delivery(attendance) }
  end

  def test_next_menu_rearms_same_attendance
    attendance = begin_menu
    original = attendance.resolution.fetch('ura_wait')
    travel(5.minutes) { choose_submenu }
    current = attendance.reload.resolution.fetch('ura_wait')
    assert_equal 'armed', current['state']
    assert_equal original['episode_key'], current['episode_key']
    assert_operator Time.iso8601(current['deadline']), :>, Time.iso8601(original['deadline'])
  end

  def test_old_job_cannot_expire_the_next_menu
    attendance = begin_menu
    original_deadline = scheduled_deadline(attendance)
    travel(5.minutes) { choose_submenu }
    travel_to(original_deadline, with_usec: true) do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_empty inactivity_demands
    end
    deadline = Time.iso8601(attendance.reload.resolution.fetch('ura_wait').fetch('deadline'))
    travel_to(deadline, with_usec: true) { confirm_menu_delivery(attendance) }
  end

  def test_faq_closure_records_one_ticket_immediately_using_the_same_protocol
    attendance = begin_menu
    mirror('incoming', '2')
    mirror('outgoing', "Podemos ajudar em algo mais?\n1 - Voltar às dúvidas de Maringá\n2 - Falar com um atendente\n" \
                       "3 - Encerrar atendimento\nDigite 0 ou voltar para retornar ao menu anterior.")
    mirror('incoming', '3')
    mirror('outgoing', 'Suporte SIVISA+ agradece o seu contato e qualquer dúvida é só mandar um oi 😁.')
    demand = inactivity_demands.sole
    assert_equal 'faq', demand.source_context['ura_disposition']
    assert_confirmed_delivery(attendance, demand)
    assert_equal 'ura_faq_resolved', demand.reload.completion_cause
    assert_equal 'resolved', bot_report_row(attendance)[:outcome]
  end

  private

  def bot_report_row(attendance)
    items = JrcServiceDesk::Glpi::BranefBotReport.new(@account).call.fetch(:items)
    items.select { |item| item[:protocol] == attendance.protocol }.sole
  end

  def assert_prompt_deadline(previous, current)
    assert_equal 'armed', current.fetch('state')
    assert_operator Time.iso8601(current.fetch('deadline')), :>, Time.iso8601(previous.fetch('deadline'))
    assert_equal previous.fetch('episode_key'), current.fetch('episode_key')
    assert_empty inactivity_demands
  end

  def choose_submenu
    mirror('incoming', '2')
    mirror('outgoing', "Em qual município deseja atendimento?\n1 - Maringá\nDigite 0 ou voltar para retornar ao menu anterior.")
  end

  def confirm_menu_delivery(attendance)
    2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    assert_confirmed_delivery(attendance, inactivity_demands.sole)
  end
end
