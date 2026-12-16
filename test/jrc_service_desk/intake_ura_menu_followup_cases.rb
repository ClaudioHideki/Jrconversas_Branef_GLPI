# frozen_string_literal: true

module IntakeUraMenuFollowupCases
  def test_invalid_option_before_initial_menu_still_starts_the_clock
    @inbox.channel.update!(webhook_url: 'https://broker.example.test/callback')
    mirror('incoming', 'oi')
    mirror('outgoing', "Opção inválida. Responda com o número de uma das opções.\n#{self.class::MENU}")
    attendance = @conversation.branef_attendances.open.sole
    wait = attendance.resolution.fetch('ura_wait')
    assert_equal 'armed', wait.fetch('state')
    travel_to(Time.iso8601(wait.fetch('deadline')), with_usec: true) { confirm_menu_delivery(attendance) }
    assert attendance.reload.resolution['closed_control']
    assert_closure_delivery(attendance, wait)
    mirror('incoming', 'oi')
    current = @conversation.branef_attendances.open.sole
    assert_operator attendance.protocol, :!=, current.protocol
    assert @conversation.reload.pending?
    assert_nil JrcServiceDesk::BranefBotClosureJob.perform_now(attendance.id)
  end

  def assert_closure_delivery(attendance, wait)
    jobs = ActiveJob::Base.queue_adapter.enqueued_jobs
    assert_equal 1, jobs.count { |job| job[:job] == JrcServiceDesk::BranefBotClosureJob && job[:args] == [attendance.id] }
    calls = []
    callback = lambda { |_url, body, kind, **opts| calls << [body, kind, opts[:delivery_id]] }
    Webhooks::Trigger.stub(:execute, callback) do
      JrcServiceDesk::BranefBotClosureJob.perform_now(attendance.id)
    end
    body, kind, delivery = calls.sole
    assert_equal 'conversation_status_changed', body.fetch(:event)
    assert_equal 'resolved', body.fetch(:status)
    assert_equal @conversation.display_id, body.fetch(:id)
    assert_equal :api_inbox_webhook, kind
    assert_equal wait.fetch('episode_key'), delivery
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
        current = attendance.reload.resolution.fetch('ura_wait')
        assert_equal 'armed', current.fetch('state')
        assert_operator Time.iso8601(current.fetch('deadline')), :>, Time.iso8601(previous.fetch('deadline'))
        assert_equal previous.fetch('episode_key'), current.fetch('episode_key')
        assert_empty inactivity_demands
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
  end

  private

  def choose_submenu
    mirror('incoming', '2')
    mirror('outgoing', "Em qual município deseja atendimento?\n1 - Maringá\nDigite 0 ou voltar para retornar ao menu anterior.")
  end

  def confirm_menu_delivery(attendance)
    2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
    assert_confirmed_delivery(attendance, inactivity_demands.sole)
  end
end
