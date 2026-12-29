# frozen_string_literal: true

class JrcServiceDesk::Intake::UraHours
  HEADER = "No momento, estamos fora do nosso horário de atendimento.\n\n" \
           'Retornaremos o contato para te auxiliar de segunda a quinta-feira, das 09h às 17h, ' \
           'e às sextas-feiras, das 09h às 16h, exceto feriados.'
  INTRO = 'Enquanto isso, você pode registrar um chamado através de um dos links abaixo, de acordo com'
  URL = 'https://atendimento.branef.com.br/plugins/formcreator/front/formdisplay.php?id='
  SECTIONS = {
    'sivisa_plus' => ['SIVISA+', 'o seu Município', { 'Alagoinhas' => 17, 'Itabuna' => 5, 'Maringá' => 18 }],
    'sisvisa' => ['SIVISA', 'o Módulo desejado', { 'Avisa' => 4, 'SISVISA Bahia' => 15, 'SERR' => 21, 'SGF' => 20, 'SISGTES' => 16 }],
    'pgcp' => ['PGCP', 'a secretaria desejada', { 'SESAB' => 2, 'SAEB' => 14, 'SEDUR' => 11 }]
  }.freeze

  # Use the deadline even if the job runs after the office opens.
  def self.local_timeout?(conversation, wait)
    return false unless conversation.account.custom_attributes['branef_ura24_inbox'] == conversation.inbox_id

    outside?(Time.iso8601(wait.fetch('deadline')))
  end

  def self.outside?(time)
    local = time.in_time_zone('America/Sao_Paulo')
    local.on_weekend? || local.hour < 9 || local.hour >= (local.friday? ? 16 : 17)
  end

  def self.abandon(conversation, attendance, wait)
    return if attendance.resolution['human_handoff'] || attendance.account_user_id || conversation.assignee_agent_bot_id

    JrcServiceDesk::BranefResolution::Transcript.capture_bot!(conversation)
    data = attendance.reload.resolution.merge('ura_wait' => wait.merge('state' => 'expired_outside_hours'),
                                              'ura_completion_cause' => 'ura_inactivity')
    attendance.assign_attributes(state: 'closed', closed_at: Time.current, resolution: data)
    conversation.finish_reopened_branef!(attendance)
  end

  def self.links(forms)
    forms.map { |name, id| "#{name}: #{URL}#{id}" }.join("\n")
  end

  NOTICES = SECTIONS.transform_values do |label, scope, forms|
    "*#{label}*\n#{HEADER}\n\n#{INTRO} #{scope}:\n\n#{links(forms)}"
  end.merge('all' => [
    HEADER, "#{INTRO} o seu sistema:",
    *SECTIONS.values.map { |label, scope, forms| "*#{label}* · #{scope.sub(/\A[oa] (seu )?/, '').capitalize}\n#{links(forms)}" }
  ].join("\n\n")).freeze
end
