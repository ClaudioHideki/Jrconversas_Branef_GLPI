# frozen_string_literal: true

class JrcServiceDesk::Intake::UraPrompt
  BACK_HINT = 'Digite 0 ou voltar para retornar ao menu anterior.'
  DESCRIPTION_PROMPT = 'Descreva o que precisa e o que já tentou (de preferência até 1.500 caracteres). ' \
                       'Se for erro, informe a tela, a mensagem exibida e o impacto. Não envie senhas ou códigos de acesso.'
  FORM_PROMPTS = [
    'Não consegui validar a informação. Confira e tente novamente.',
    'Informe o CPF relacionado ao atendimento:',
    'Qual é o seu e-mail para retorno sobre o atendimento?',
    'Informe o CNPJ relacionado ao atendimento:',
    'Informe um e-mail para retorno sobre o pedido:',
    'Informe seu nome completo para registrar junto ao pedido:',
    DESCRIPTION_PROMPT,
    'Não consegui validar a informação. Confira e tente novamente; se não for possível, encaminharei à equipe.'
  ].freeze
  FAQ_CLOSURES = {
    'Agradecemos seu contato e até mais! 🥰' => '2',
    'Suporte SISVISA agradece o seu contato e qualquer dúvida é só mandar um oi.' => '1',
    'Suporte SIVISA+ agradece o seu contato e qualquer dúvida é só mandar um oi 😁.' => '3'
  }.freeze

  # The Broker prepends one validation line when the previous menu was still waiting.
  # Only the exact configured menu may start this clock.
  def self.initial?(text, checksum)
    return true if Digest::SHA256.hexdigest(text) == checksum

    notice, menu = text.split(/\r?\n/, 2)
    return false unless menu && notice.match?(/\AOpção inválida[.!][^\r\n]{0,180}\z/i)

    Digest::SHA256.hexdigest(menu) == checksum
  end

  def self.followup?(text)
    normalized = text.gsub("\r\n", "\n").strip
    FORM_PROMPTS.include?(normalized) || (normalized.end_with?(BACK_HINT) && normalized.match?(/^\d+ - /))
  end

  def self.faq_closure?(text, prompt, input)
    choice = FAQ_CLOSURES[text]
    choice && input.strip == choice && prompt.match?(/^#{choice} - (?:Não, pode encerrar o atendimento\.|Encerrar atendimento)\s*$/)
  end

  def self.ticket_text(demand, description)
    protocol = demand.source_context['branef_protocol']
    title = "Atendimento pela URA - #{demand.episode_key}"
    title = "[#{protocol}] #{title}" if protocol
    attendance = demand.conversation.branef_attendances.find_by(id: demand.source_context['attendance_id'])
    body = ["Protocolo #{protocol || demand.episode_key}. #{description}", attendance&.transcript.presence].compact.join("\n\n")
    { 'name' => title, 'content' => body }
  end
end
