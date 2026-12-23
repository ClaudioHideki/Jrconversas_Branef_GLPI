# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::Transcript
  def self.handoff!(conversation)
    return unless JrcServiceDesk::BranefAttendance.enabled?(conversation)

    attendance = conversation.branef_attendances.open.first
    return unless attendance && !attendance.resolution.key?('human_handoff')

    boundary = { 'after_message_id' => conversation.messages.maximum(:id), 'at' => Time.current.iso8601(6) }
    attendance.update!(resolution: attendance.resolution.merge('human_handoff' => boundary))
  end

  def self.capture_bot!(conversation)
    return unless JrcServiceDesk::BranefAttendance.enabled?(conversation)

    attendance = conversation.branef_attendances.open.first
    return unless attendance

    last_id = conversation.messages.maximum(:id)
    content = new(attendance).bot(first_id: attendance.first_message_id, last_id: last_id)
    attendance.update!(transcript: content, last_message_id: last_id)
  end

  def initialize(attendance)
    @attendance = attendance
    @conversation = attendance.conversation
  end

  def human(first_id:, last_id:)
    render(human_rows(first_id, last_id), robot: false)
  end

  def public_dialogue(limit: 100)
    raise ArgumentError unless @attendance.last_message_id && @attendance.closed_at

    human_rows(@attendance.first_message_id, @attendance.last_message_id)
      .where(message_type: [:incoming, :outgoing]).where.not(content: [nil, ''])
      .reorder(id: :desc).limit(limit).to_a.reverse
  end

  def human_rows(first_id, last_id)
    rows = messages(first_id, last_id)
    boundary = @attendance.resolution.dig('human_handoff', 'after_message_id')
    if boundary
      rows = rows.where('id > ?', boundary)
    elsif (transferred_at = legacy_handoff_at)
      rows = rows.where('created_at >= ?', transferred_at)
    end
    rows.where("message_type = :incoming OR sender_type = 'User'", incoming: Message.message_types.fetch('incoming'))
  end
  private :human_rows

  def bot(first_id:, last_id:)
    render(messages(first_id, last_id), robot: true)
  end

  private

  def messages(first_id, last_id)
    @conversation.messages.where(id: first_id..last_id, private: false, message_type: [:incoming, :outgoing, :template])
                 .order(:id).includes(:sender, :attachments)
  end

  def legacy_handoff_at
    first = @conversation.messages.find(@attendance.first_message_id)
    receipts = JrcFlowEffectReceipt.where(
      account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
      conversation_id: @conversation.id, operation: 'domain', created_at: first.created_at..
    )
    receipts.where("domain_result ->> 'command' = ?", 'service_desk_handoff').order(:created_at, :id).pick(:created_at)
  end

  def render(rows, robot:)
    rows.filter_map do |message|
      text = content(message)
      next if text.blank?

      "[#{message.created_at.iso8601}] #{speaker(message, robot)}: #{text}"
    end.join("\n").presence || 'Sem mensagens públicas nesta etapa do atendimento.'
  end

  def content(message)
    text = ActionView::Base.full_sanitizer.sanitize(message.content.to_s)
    [text.presence, ('[Anexo]' if message.attachments.any?), satisfaction(message)].compact.join(' ')
  end

  def speaker(message, robot)
    role = robot ? 'Automação' : 'Atendente'
    role = 'Cliente' if message.incoming?
    return role if robot && !message.incoming?

    [role, message.sender&.try(:name).to_s.squish.presence].compact.join(' · ')
  end

  def satisfaction(message)
    return unless message.input_csat?

    response = message.content_attributes.dig('submitted_values', 'csat_survey_response')
    return unless response.is_a?(Hash) && response['rating'].present?

    feedback = ActionView::Base.full_sanitizer.sanitize(response['feedback_message'].to_s)
    "[Resposta do cliente à pesquisa: #{response['rating']} #{feedback}]"
  end
end
