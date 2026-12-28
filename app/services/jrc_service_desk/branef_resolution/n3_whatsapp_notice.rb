# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::N3WhatsappNotice
  MARKER = 'jrc_branef_n3_notice'
  INTERNAL_MARKER = 'jrc_branef_n3_note'
  PENDING = 'n3_whatsapp_pending'

  def self.production_start
    return unless ENV['BRANEF_N3_RETURN_CHANNEL'] == 'whatsapp'

    value = ENV.fetch('BRANEF_N3_WHATSAPP_START_AT', '')
    return unless value.match?(/T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2})\z/)

    Time.iso8601(value)
  rescue ArgumentError
    nil
  end

  def initialize(attendance, conversation, actor)
    @attendance = attendance
    @conversation = conversation
    @actor = actor
  end

  # The caller holds both locks and commits the message, the Broker obligation
  # and the attendance receipt together.
  def enqueue(result)
    return unless ready? && eligible?(result)

    marker = { 'ticket_id' => Integer(result.fetch('ticket_id')), 'solution_id' => Integer(result.fetch('solution_id')),
               'protocol' => @attendance.protocol, 'contact_id' => @conversation.contact_id }
    message = @conversation.messages.create!(
      account: @conversation.account, inbox: @conversation.inbox, sender: @actor, message_type: :outgoing,
      content: text(marker), additional_attributes: { MARKER => marker }
    )
    obligation = JrcBrokerWebhookObligation.find_by!(message: message, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
    { 'message_id' => message.id, 'obligation_id' => obligation.id, 'solution_id' => marker.fetch('solution_id') }
  end

  def pending?(result)
    production_eligible?(result) && eligible_contact? && !ready?
  end

  private

  def ready?
    @conversation.resolved? && !@conversation.branef_attendances.open.exists?
  end

  def eligible?(result)
    ENV['BRANEF_N3_RETURN_CHANNEL'] == 'whatsapp' && eligible_contact? && (test_contact? || production_eligible?(result))
  end

  def test_contact?
    scope = [@conversation.account_id, @conversation.inbox_id, @conversation.contact_id].join('/')
    ENV['BRANEF_N3_WHATSAPP_TEST_SCOPE'] == scope && @conversation.branef_attendances.order(id: :desc).pick(:id) == @attendance.id
  end

  def production_eligible?(result)
    scope = [@conversation.account_id, @conversation.inbox_id].join('/')
    return false unless ENV['BRANEF_N3_WHATSAPP_SCOPE'] == scope

    start = self.class.production_start
    solved_at = result['solved_at']
    start && solved_at.present? && Time.iso8601(solved_at) >= start
  end

  def eligible_contact?
    return false if @attendance.resolution['n3_whatsapp'] || @attendance.resolution['branef_n3_whatsapp']
    return false if @conversation.muted? || !@attendance.closed_at || @conversation.inbox.channel_type != 'Channel::Api'

    JrcBrokerInboxBinding.exists?(account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
  end

  def text(marker)
    "BRANEF | Retorno do chamado ##{marker.fetch('ticket_id')}\nProtocolo #{marker.fetch('protocol')}\n" \
      'O Suporte N3 solucionou o chamado. Se ainda precisar de ajuda, envie uma nova mensagem por aqui.'
  end
end
