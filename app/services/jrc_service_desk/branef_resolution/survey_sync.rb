# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::SurveySync
  def initialize(attendance, response)
    @attendance = attendance
    @response = response
    @conversation = attendance.conversation
    member = attendance.account_user
    raise Pundit::NotAuthorizedError unless member&.account_id == @conversation.account_id

    @identity = { account: @conversation.account, user: member.user, account_user: member }
  end

  def call
    access = authorize!
    reference = ticket_reference(access)
    receipt = prior_receipt(access) || deliver(access, reference)
    return if receipt[:state] == 'succeeded'

    raise JrcServiceDesk::Glpi::Error.new(receipt[:error_code].presence || 'csat_delivery_unconfirmed', 409)
  end

  private

  def key
    "branef-resolution/#{@attendance.protocol}/csat/#{@response.id}"
  end

  def authorize!
    valid = JrcServiceDesk::BranefAttendance.enabled?(@conversation) && ConversationPolicy.new(@identity, @conversation).show? &&
            @response.conversation_id == @conversation.id && @response.message.content_attributes['branef_protocol'] == @attendance.protocol
    raise Pundit::NotAuthorizedError unless valid

    JrcServiceDesk::BranefResolution::Permission.access!(@identity)
  end

  def ticket_reference(access)
    identity = { glpi_connection_id: access.connection.id, itemtype: 'Ticket', remote_id: @attendance.remote_id }
    links = JrcServiceDesk::GlpiReferenceLink.where(account_id: @conversation.account_id, conversation_id: @conversation.id)
    link = links.joins(:glpi_reference).find_by(JrcServiceDesk::GlpiReference.table_name => identity)
    raise Pundit::NotAuthorizedError unless link

    JrcServiceDesk::Glpi::Reference.new(link.glpi_reference.reference)
  end

  def prior_receipt(access)
    JrcServiceDesk::GlpiCommand.find_by(
      account_id: @conversation.account_id, glpi_connection: access.connection,
      account_user: @attendance.account_user, idempotency_key: key
    )&.receipt
  end

  def deliver(access, reference)
    ticket = JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      reference.authorize!(access: access, client: client, operational: true)
    end
    content = "[#{@attendance.protocol}] Pesquisa de satisfação respondida pelo cliente no WhatsApp: #{@response.rating}/5."
    JrcServiceDesk::Glpi::AutomationCommand.new(authorizer: -> { authorize! }).call(
      user_context: @identity, reference: reference.values,
      operation: 'followup.create', attributes: { 'content' => content, 'is_private' => 0 }, idempotency_key: key,
      expected_version: ticket.fetch('date_mod')
    )
  end
end
