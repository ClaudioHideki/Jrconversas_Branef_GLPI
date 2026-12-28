# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::HandoffNote
  SYSTEMS = { 'sisvisa' => 'SISVISA', 'sivisa_plus' => 'SIVISA+', 'pgcp' => 'PGCP' }.freeze
  PROFILES = { 'regulado' => 'Estabelecimento', 'agente_da_visa' => 'Vigilância Sanitária' }.freeze
  LOCATIONS = { 'maringa' => 'Maringá', 'sesab' => 'SESAB', 'saeb' => 'SAEB', 'sedur' => 'SEDUR' }.freeze
  REASONS = { 'question' => 'Dúvida', 'request' => 'Solicitação', 'bug' => 'Erro', 'improvement' => 'Melhoria' }.freeze

  def initialize(conversation, input)
    @conversation = conversation
    @input = input
    @attendance = conversation.branef_attendances.open.first
    @fields = @attendance&.resolution || {}
  end

  def text
    parts = ["Dados da coleta · #{@attendance&.protocol || 'Triagem'}", route]
    team = @conversation.team
    parts << "Fila: #{team.name}" if team
    parts << topic
    parts << "Documento: #{@fields['requester_document']}" if @fields['requester_document']
    parts << "E-mail: #{@fields['requester_email']}" if @fields['requester_email']
    parts << "Relato: #{description}" if description.present?
    parts << 'Confira a categoria antes de resolver ou abrir um chamado.'
    parts.compact_blank.join("\n")
  end

  private

  def route
    location = @input['location'].to_s
    [SYSTEMS[@input['system']], LOCATIONS.fetch(location, location.capitalize), PROFILES[@input['profile']]].compact_blank.join(' · ')
  end

  def topic
    selection = @fields.dig('ura_route', 'selectors') || {}
    [REASONS[selection['reason']], selection['subject_label']].compact_blank.join(' · ')
  end

  def description
    @input['description'].to_s.gsub(%r{\b\d{2,3}[. ]?\d{3}[. ]?\d{3}(?:[/ ]?\d{4})?[- ]?\d{2}\b}, '[documento]').strip.first(1600)
  end
end
