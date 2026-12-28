# frozen_string_literal: true

module IntakeUraSelectionCases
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
end
