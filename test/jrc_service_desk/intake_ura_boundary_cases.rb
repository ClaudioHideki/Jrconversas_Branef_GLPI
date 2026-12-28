# frozen_string_literal: true

module IntakeUraBoundaryCases
  def test_new_customer_input_during_faq_delivery_has_its_own_protocol
    configure_bot_queue
    previous = close_synthetic_faq
    demand = inactivity_demands.sole
    mirror('incoming', 'Novo assunto')
    current = @conversation.branef_attendances.open.sole
    assert previous.id != current.id
    assert_equal @conversation.messages.incoming.maximum(:id), current.first_message_id
    mirror('outgoing', self.class::MENU)
    repeat_delivery(demand)
    assert_separate_results(previous, current, demand)
  ensure
    ENV['BRANEF_GLPI_BOT_GROUP_ID'] = @previous_bot
  end

  def test_standard_menu_closes_pgcp_with_readable_title
    attendance = close_synthetic_faq
    demand = inactivity_demands.sole
    text = JrcServiceDesk::Intake::UraPrompt.ticket_text(demand, 'Orientação')
    assert_equal "[#{attendance.protocol}] Atendimento pela URA", text.fetch('name')
  end

  def close_synthetic_faq
    attendance = begin_menu
    mirror('incoming', '1')
    mirror('outgoing', standard_menu)
    mirror('incoming', '3')
    mirror('outgoing', 'Agradecemos seu contato e até mais! 🥰')
    attendance
  end

  def test_standard_menu_closes_pgcp_without_borrowing_another_systems_category
    choice = JrcServiceDesk::Intake::UraSelection
    city = choice.select({ 'system' => 'sivisa_plus' }, "Município\n3 - Maringá", '3')
    person = choice.select(city, "Perfil\n1 - Sou um Estabelecimento", '1')
    selected = choice.select(person, "Menu\n9 - O sistema solicita PBA para Licença Inicial ou Renovação", '9')
    assert_equal %w[sivisa_plus maringa regulado question documentacao], selected.values_at(*%w[system location profile reason subject])
    assert_equal({ 'system' => 'pgcp' }, choice.select(selected, "Sistema\n3 - PGCP", '3'))
    assert_empty choice.select(selected, "Menu\n9 - Outro assunto", '0')
    assert_nil choice.select(person, "Menu\n9 - Outro assunto", '9')['subject']
  end

  def test_bot_group_must_be_recursive_and_have_a_verified_ancestor
    group = { 'entities_id' => 1, 'is_recursive' => 1 }
    rows = { 'Entity/24' => { 'id' => 24, 'entities_id' => 10 }, 'Entity/10' => { 'id' => 10, 'entities_id' => 1 } }
    client = Object.new
    client.define_singleton_method(:get) { |path| rows.fetch(path) }
    policy = JrcServiceDesk::Intake::UraBotGroup
    assert policy.applies?(client, group, 24)
    assert_equal false, policy.applies?(client, group.merge('is_recursive' => 0), 24)
    rows['Entity/10']['entities_id'] = 24
    assert_equal false, policy.applies?(client, group, 24)
    rows['Entity/10']['entities_id'] = 0
    assert_equal false, policy.applies?(client, group, 24)
  end

  def test_menu_choices_are_saved_before_the_automatic_farewell
    attendance = begin_menu
    mirror('incoming', '1')
    choose('2', 'SIVISA+ (Maringá, Itabuna e Alagoinhas)')
    choose('3', 'Maringá')
    choose('1', 'Sou um Estabelecimento')
    choose('9', 'O sistema solicita PBA para Licença Inicial ou Renovação')
    path = attendance.reload.resolution.dig('ura_wait', 'navigation')
    assert_equal %w[sivisa_plus maringa regulado question documentacao], path.values_at(*%w[system location profile reason subject])
  end

  def choose(number, label)
    hint = JrcServiceDesk::Intake::UraPrompt::BACK_HINT
    mirror('outgoing', "Escolha uma opção\n#{number} - #{label}\n#{hint}")
    mirror('incoming', number)
  end

  def assert_separate_results(previous, current, demand)
    assert_equal 'confirmed', demand.reload.state, demand.error_code
    assert_equal demand.remote_id, previous.reload.remote_id
    assert_equal 'armed', current.reload.resolution.dig('ura_wait', 'state')
    assert_equal current.id, @conversation.branef_attendances.open.sole.id
    assert @conversation.reload.pending?
    assert_nil current.remote_id
    assert_equal false, JrcServiceDesk::Intake::Notification.owns_conversation?(@conversation)
    assert_no_previous_ticket(current)
    assert_single_post('Ticket')
    assert_single_post('ITILSolution')
  end

  def assert_no_previous_ticket(current)
    links = JrcServiceDesk::GlpiReferenceLink.where(conversation: @conversation).joins(:glpi_reference)
    demands = JrcServiceDesk::IntakeDemand.where(conversation: @conversation)
    assert_equal 1, links.count
    records = JrcServiceDesk::BranefResolution::TicketCycle.current_records(demands, links, current, 1.day.ago)
    records.each { |rows| assert_empty rows.to_a }
  end
end
