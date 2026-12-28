# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::Source
  include JrcServiceDesk::BranefResolution::TicketDestination

  def initialize(attendance)
    @attendance = attendance
    @conversation = attendance.conversation
    @selection = attendance.resolution
    member = attendance.account_user
    raise Pundit::NotAuthorizedError unless member && member.account_id == @conversation.account_id &&
                                          JrcServiceDesk::BranefAttendance.enabled?(@conversation)

    @identity = { account: @conversation.account, user: member.user, account_user: member }
    @access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
    authorize!
    @command = JrcServiceDesk::Glpi::AutomationCommand.new(authorizer: -> { authorize! })
  end

  def deliver!
    JrcServiceDesk::BranefResolution::EscalationReceipt.set(attendance: @attendance) { deliver_ticket! }
  end

  def deliver_ticket!
    ticket = existing_ticket
    return confirm_completed_ticket(ticket) if ticket && @selection['n3_return'] && expected_status == 5

    attributes = ticket ? existing_ticket_attributes(ticket) : creation_attributes
    outcome = deliver_history(ticket, attributes)
    verify_escalation!(ticket) if @selection['n3_group_id']
    verify_delivery!(attributes, ticket)
    JrcServiceDesk::BranefResolution::TicketCycle.confirm(@attendance, outcome.fetch('id'))
  end

  def deliver_history(ticket, attributes)
    protocol = @selection['intent'] ? "#{@attendance.protocol}/#{@selection['intent']}" : @attendance.protocol
    history = @attendance.transcript
    history = "Documento informado na URA: #{@selection['requester_document']}\n\n#{history}" if !ticket && @selection['requester_document']
    JrcServiceDesk::BranefResolution::Workflow.new(self).call(protocol: protocol, ticket: ticket,
      attributes: attributes, history: history, solution: @selection['solution'])
  end

  def create(attributes, key)
    destination = @selection.slice('connection_id', 'connection_version').merge('entity_id' => route.fetch('entity_id'))
    receipt = prior_receipt(key) || @command.create(user_context: @identity, destination: destination, attributes: attributes,
      idempotency_key: key, branef_new: @selection['opening_status'] == 1, planned_intake_status: attributes['status'] == 3)
    verify_receipt!(receipt)
    reference(receipt.fetch(:remote_id), destination.fetch('entity_id'))
    link_ticket!
    read_ticket
  end

  def update(ticket, attributes, key)
    apply('ticket.update', attributes, key)
    ticket.merge(attributes)
  end

  def append(_ticket, content, key)
    apply('followup.create', { 'content' => content, 'is_private' => 0 }, key)
  end

  private

  def verify_delivery!(attributes, ticket)
    category = attributes.fetch('itilcategories_id') { ticket.fetch('itilcategories_id') }
    current = confirm_status
    return if current['status'].to_i == expected_status && category.to_i.positive? && current['itilcategories_id'].to_i == category.to_i

    raise JrcServiceDesk::Glpi::Error.new('ticket_status_unconfirmed', 409)
  end

  def expected_status
    @selection['intent'] == 'resolve' ? 5 : @selection.fetch('opening_status', 3)
  end

  def confirm_status
    current = read_ticket
    return current if expected_status == 1 || current['status'].to_i == expected_status

    operation = expected_status == 5 ? 'ticket.solve' : 'ticket.plan'
    content = @selection['solution'].presence || "Atendimento solucionado pelo atendente. #{@selection['subject']}"
    attributes = expected_status == 5 ? { 'content' => content } : {}
    apply(operation, attributes, "branef-resolution/#{@attendance.protocol}/#{operation}")
    read_ticket
  end

  def authorize!
    valid = ConversationPolicy.new(@identity, @conversation).show? && @access.context.capability?(:conversations_link) &&
            @access.connection.primary_source? && @access.connection.id == @selection['connection_id'] &&
            @access.connection.lock_version == @selection['connection_version'] &&
            JrcServiceDesk::BranefAttendance.enabled?(@conversation)
    raise Pundit::NotAuthorizedError unless valid
  end

  def existing_ticket
    return intake_ticket(@selection['demand_id']) if @selection['demand_id']
    return linked_ticket! if @attendance.remote_id
    return unless (id = @selection['reference_id'])

    row = JrcServiceDesk::GlpiReference.where(account_id: @conversation.account_id, glpi_connection: @access.connection).find(id)
    reference(row.remote_id, row.entity_id)
    read_ticket
  end

  def intake_ticket(id)
    @demand = JrcServiceDesk::IntakeDemand.where(account_id: @conversation.account_id, conversation_id: @conversation.id).find(id)
    raise JrcServiceDesk::BranefResolution::IntakePending if %w[queued sending].include?(@demand.state)

    return inactivity_ticket if @demand.source_context['ura_inactivity']

    raise JrcServiceDesk::Glpi::Error.new('intake_requires_reconciliation', 409) unless @demand.remote_id

    mapping = JrcServiceDesk::Intake::Mapping.new(@demand)
    reference(@demand.remote_id, mapping.route.fetch('entity_id'))
    link_ticket!
    read_ticket
  end

  def inactivity_ticket
    if @demand.remote_id
      entity = @demand.intake_configuration.mappings.fetch('ura_inactivity_test').fetch('entity_id')
      raise JrcServiceDesk::Glpi::Error.new('entity_mismatch', 409) unless entity.to_i == route.fetch('entity_id').to_i

      reference(@demand.remote_id, entity)
      link_ticket!
      return read_ticket
    end
    return if @demand.state == 'rejected' && @demand.delivery_receipts.empty? &&
              !JrcServiceDesk::GlpiCommand.exists?(account_id: @conversation.account_id, idempotency_key: "intake/#{@demand.episode_key}/ticket")

    raise JrcServiceDesk::Glpi::Error.new('intake_requires_reconciliation', 409)
  end

  def route
    config = JrcServiceDesk::IntakeConfiguration.where(account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
                                                .find(@selection.fetch('configuration_id'))
    raise JrcServiceDesk::Glpi::Error.new('intake_not_ready', 422) unless config.enabled? && config.remote_writes_enabled?

    config.mappings.fetch('routes').fetch(@selection.fetch('route_index'))
  end

  def existing_ticket_attributes(ticket)
    subject = @selection['subject'].presence || @demand&.normalized_input&.fetch('subject_label', nil).presence ||
              ticket.fetch('name').delete_prefix("[#{@attendance.protocol}] ")
    attributes = { 'name' => title(subject) }
    if @selection.key?('route_index')
      attributes['itilcategories_id'] = route.fetch('category_id')
    elsif @demand && ticket['itilcategories_id'].to_i.zero?
      attributes['itilcategories_id'] = JrcServiceDesk::Intake::Mapping.new(@demand).route.fetch('category_id')
    end
    attributes
  end

  def title(subject)
    "[#{@attendance.protocol}] #{subject}".first(255)
  end

  def reference(remote_id, entity_id)
    @reference = JrcServiceDesk::Glpi::Reference.new('account_id' => @conversation.account_id, 'connection_id' => @access.connection.id,
      'itemtype' => 'Ticket', 'remote_id' => remote_id, 'entity_id' => entity_id)
    @attendance.update!(remote_id: remote_id)
  end

  def read_ticket
    with_client { |client| @reference.authorize!(access: @access, client: client, operational: true) }
  end

  def link_ticket!
    record = with_client { |client| @reference.record!(access: @access, client: client, operational: true) }
    JrcServiceDesk::GlpiReferenceLink.find_or_create_by!(account: @conversation.account, glpi_reference: record,
      conversation: @conversation, unit_id: record.unit_id) { |link| link.account_user = @attendance.account_user }
  end

  def apply(operation, attributes, key)
    receipt = prior_receipt(key) || @command.call(user_context: @identity, reference: @reference.values, operation: operation,
      attributes: attributes, idempotency_key: key, expected_version: read_ticket.fetch('date_mod'), branef_plan: operation == 'ticket.plan')
    verify_receipt!(receipt)
  end

  def prior_receipt(key)
    JrcServiceDesk::GlpiCommand.find_by(account_id: @conversation.account_id, glpi_connection: @access.connection,
      account_user: @attendance.account_user, idempotency_key: key)&.receipt
  end

  def verify_receipt!(receipt)
    return if receipt[:state] == 'succeeded'

    raise JrcServiceDesk::Glpi::Error.new(receipt[:error_code].presence || 'delivery_unconfirmed', 409)
  end

  def with_client(&block)
    JrcServiceDesk::Glpi::Client.new(@access.connection).session(&block)
  end
end
