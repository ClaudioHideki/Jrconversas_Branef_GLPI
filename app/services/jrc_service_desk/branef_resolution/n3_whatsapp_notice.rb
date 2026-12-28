# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::N3WhatsappNotice
  MARKER = 'jrc_branef_n3_notice'
  INTERNAL_MARKER = 'jrc_branef_n3_note'

  def initialize(attendance, conversation, actor)
    @attendance = attendance
    @conversation = conversation
    @actor = actor
  end

  # The caller holds both locks and commits the message, the Broker obligation
  # and the attendance receipt together.
  def enqueue(result)
    return unless selected?
    return if @attendance.resolution['n3_whatsapp'] || @attendance.resolution['branef_n3_whatsapp']

    marker = { 'ticket_id' => Integer(result.fetch('ticket_id')), 'solution_id' => Integer(result.fetch('solution_id')),
               'protocol' => @attendance.protocol, 'contact_id' => @conversation.contact_id }
    message = @conversation.messages.create!(
      account: @conversation.account, inbox: @conversation.inbox, sender: @actor, message_type: :outgoing,
      content: text(marker), additional_attributes: { MARKER => marker }
    )
    obligation = JrcBrokerWebhookObligation.find_by!(message: message, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
    { 'message_id' => message.id, 'obligation_id' => obligation.id, 'solution_id' => marker.fetch('solution_id') }
  end

  private

  def selected?
    scope = [@conversation.account_id, @conversation.inbox_id, @conversation.contact_id].join('/')
    return false unless ENV['BRANEF_N3_WHATSAPP_TEST_SCOPE'] == scope && @conversation.inbox.channel_type == 'Channel::Api'
    return false if @conversation.muted? || !@attendance.closed_at || !@conversation.resolved?
    return false unless @conversation.branef_attendances.order(id: :desc).pick(:id) == @attendance.id

    JrcBrokerInboxBinding.exists?(account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
  end

  def text(marker)
    "BRANEF | Retorno do chamado ##{marker.fetch('ticket_id')}\nProtocolo #{marker.fetch('protocol')}\n" \
      'O Suporte N3 solucionou o chamado. Se ainda precisar de ajuda, envie uma nova mensagem por aqui.'
  end
end
