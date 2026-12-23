# frozen_string_literal: true

module IntakeUraMenuClosureCases
  def test_standard_menu_closes_pgcp_once_with_option_three
    configure_bot_queue
    attendance = begin_menu
    mirror('incoming', '1')
    mirror('outgoing', standard_menu)
    mirror('incoming', '3')
    mirror('outgoing', 'Agradecemos seu contato e até mais! 🥰')
    demand = inactivity_demands.sole
    assert_equal 'faq', demand.source_context['ura_disposition']
    assert_confirmed_delivery(attendance, demand)
    assert_equal 'ura_faq_resolved', demand.reload.completion_cause
    assert_equal 'resolved', bot_report_row(attendance)[:outcome]
    assert_bot_destination(demand, attendance)
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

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

  def test_standard_menu_requires_the_displayed_exit_and_a_known_farewell
    prompt = JrcServiceDesk::Intake::UraPrompt
    prompt::FAQ_CLOSURES.each_key do |farewell|
      assert prompt.faq_closure?(farewell, standard_menu, '3')
      assert_equal false, prompt.faq_closure?(farewell, standard_menu, '1')
      assert_equal false, prompt.faq_closure?(farewell, standard_menu, '2')
    end
    assert_equal false, prompt.faq_closure?('Outra mensagem', standard_menu, '3')
  end

  def test_legacy_menus_require_their_original_key
    prompt = JrcServiceDesk::Intake::UraPrompt
    pgcp = 'Agradecemos seu contato e até mais! 🥰'
    sisvisa = 'Suporte SISVISA agradece o seu contato e qualquer dúvida é só mandar um oi.'
    [pgcp, sisvisa].zip(%w[2 1]).each do |farewell, key|
      menu = "#{key} - Não, pode encerrar o atendimento.\n3 - Sim, quero falar com um atendente."
      assert prompt.faq_closure?(farewell, menu, key)
      assert_equal false, prompt.faq_closure?(farewell, menu, '3')
      assert_equal false, prompt.faq_closure?(farewell, '3 - Encerrar atendimento', '3')
    end
  end

  def test_document_with_return_hint_keeps_the_inactivity_clock
    attendance = begin_menu
    original = attendance.resolution.fetch('ura_wait')
    travel(2.minutes) do
      mirror('incoming', '1')
      mirror('outgoing', "Informe o CPF relacionado ao atendimento:\nDigite 0 ou voltar para retornar ao menu anterior.")
      assert_prompt_deadline(original, attendance.reload.resolution.fetch('ura_wait'))
    end
  end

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
    assert_separate_cycle(attendance)
  end

  def assert_separate_cycle(attendance)
    mirror('incoming', 'oi')
    current = @conversation.branef_attendances.open.sole
    assert_operator attendance.protocol, :!=, current.protocol
    assert @conversation.reload.pending?
    assert_nil JrcServiceDesk::BranefBotClosureJob.perform_now(attendance.id)
  end

  def assert_closure_delivery(attendance, wait)
    jobs = ActiveJob::Base.queue_adapter.enqueued_jobs
    assert_equal 1, (jobs.count { |job| job[:job] == JrcServiceDesk::BranefBotClosureJob && job[:args] == [attendance.id] })
    assert_callback_payload(attendance.id, wait.fetch('episode_key'))
  end

  def assert_callback_payload(id, key)
    calls = []
    callback = ->(_url, body, kind, **opts) { calls << [body, kind, opts[:delivery_id]] }
    Webhooks::Trigger.stub(:execute, callback) do
      JrcServiceDesk::BranefBotClosureJob.perform_now(id)
    end
    body, kind, delivery = calls.sole
    assert_equal 'conversation_status_changed', body.fetch(:event)
    assert_equal 'resolved', body.fetch(:status)
    assert_equal @conversation.display_id, body.fetch(:id)
    assert_equal :api_inbox_webhook, kind
    assert_equal key, delivery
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

  def standard_menu
    "Posso ajudar em algo mais?\n1 - Outra dúvida\n2 - Falar com um atendente\n3 - Encerrar atendimento\n" \
      'Digite 0 ou voltar para retornar ao menu anterior.'
  end
end
