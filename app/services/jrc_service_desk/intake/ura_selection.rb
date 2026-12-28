# frozen_string_literal: true

# Only match choices actually offered by the authenticated menu for this cycle.
class JrcServiceDesk::Intake::UraSelection
  SYSTEMS = { 'SISVISA (Bahia)' => 'sisvisa', 'SIVISA+ (Maringá, Itabuna e Alagoinhas)' => 'sivisa_plus', 'PGCP' => 'pgcp' }.freeze
  PLACES = { 'Maringá' => 'maringa', 'Itabuna' => 'itabuna', 'Alagoinhas' => 'alagoinhas',
             'SESAB' => 'sesab', 'SEDUR' => 'sedur', 'SAEB' => 'saeb' }.freeze
  SUBJECTS = {
    'Problemas com login e acesso ao sistema' => 'acesso_e_cadastro',
    'Perdi meu acesso ou cadastrei o e-mail incorreto' => 'acesso_e_cadastro',
    'Perdi o meu acesso ou cadastrei meu usuário com o e-mail errado.' => 'acesso_e_cadastro',
    'Como acessar o PGCP?' => 'acesso_e_cadastro',
    'Como faço para recuperar minha senha?' => 'acesso_e_cadastro',
    'Como solicitar o alvará da vigilância sanitária no SIVISA+?' => 'alvara',
    'Sou pessoa física, posso pedir alvará para o meu CPF?' => 'alvara',
    'Como solicitar a Licença Inicial?' => 'alvara',
    'Como solicitar a Renovação de Licença?' => 'alvara',
    'Sou pessoa física, posso solicitar alvará para o meu CPF?' => 'alvara',
    'O sistema solicita PBA para Licença Inicial ou Renovação' => 'documentacao',
    'Dúvidas sobre os documentos solicitados' => 'documentacao',
    'Dúvidas sobre documentos solicitados nos processos.' => 'documentacao',
    'Dúvidas sobre o processo de Assunção.' => 'assuncao',
    'Como saber o andamento do meu processo?' => 'como_utilizar_o_sistema'
  }.freeze

  def self.select(previous, menu, value)
    return {} if %w[0 voltar].include?(value.downcase)
    return previous unless value.match?(/\A[1-9]\d?\z/)

    label = menu.lines.map(&:strip).find { |line| line.start_with?("#{value} - ") }&.delete_prefix("#{value} - ")
    return previous unless label
    return { 'system' => 'sisvisa', 'location' => 'bahia' } if SYSTEMS[label] == 'sisvisa'
    return { 'system' => SYSTEMS[label] } if SYSTEMS.key?(label)
    return previous.slice('system').merge('location' => PLACES[label]) if PLACES.key?(label)

    classify(previous, label)
  end

  def self.classify(previous, label)
    base = previous.slice('system', 'location')
    return base.merge('profile' => 'regulado') if label == 'Sou um Estabelecimento'
    return base.merge('profile' => 'agente_da_visa') if label.start_with?('Sou da Vigilância')

    path = previous.slice('system', 'location', 'profile')
    return path.merge('reason' => 'question', 'subject' => SUBJECTS[label]) if SUBJECTS.key?(label)
    return path if ['Outra dúvida', 'Informar os dados do pedido', 'Voltar aos menus de dúvidas'].include?(label)

    previous
  end

  def self.match(configuration, path)
    return unless path && path['subject'] && path['location'] && path['system']

    keys = JrcServiceDesk::Intake::Mapping::SELECTORS
    matches = configuration.mappings.fetch('routes').select { |route| route.values_at(*keys) == path.values_at(*keys) }
    matches.first if matches.one? && matches.first['category_id'].to_i.positive?
  end

  def self.destination(demand)
    base = demand.intake_configuration.mappings.fetch('ura_inactivity_test')
    selected = demand.source_context.fetch('bot_route', {}).slice('entity_id', 'category_id')
    base = base.except('category_id') if selected['entity_id'] && selected['entity_id'] != base['entity_id']
    JrcServiceDesk::Intake::UraInactivity.route!(base.merge(selected))
  end

  def self.bot_route(conversation, path)
    return {} unless path && path['location'] && path['system']

    config = JrcServiceDesk::IntakeConfiguration.find_by(account_id: conversation.account_id, inbox_id: conversation.inbox_id,
                                                        current: true, enabled: true, remote_writes_enabled: true)
    return {} unless config

    route = match(config, path)
    return route.slice('entity_id', 'category_id') if route

    rows = config.mappings.fetch('routes').select { |row| row.values_at('system', 'location') == path.values_at('system', 'location') }
    ids = rows.pluck('entity_id').compact.uniq
    ids.one? ? { 'entity_id' => ids.first } : {}
  end
end
