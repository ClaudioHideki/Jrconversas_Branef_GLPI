# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::Source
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
    ticket = existing_ticket
    return confirm_completed_ticket(ticket) if ticket && @selection['n3_return'] && expected_status == 5

    attributes = ticket ? existing_ticket_attributes(ticket) : creation_attributes
    protocol = @selection['intent'] ? "#{@attendance.protocol}/#{@selection['intent']}" : @attendance.protocol
    outcome = JrcServiceDesk::BranefResolution::Workflow.new(self).call(protocol: protocol, ticket: ticket,
      attributes: attributes, history: @attendance.transcript, solution: @selection['solution'])
    confirm_escalation! if @selection['n3_group_id']
    category = attributes.fetch('itilcategories_id') { ticket.fetch('itilcategories_id') }
    current = confirm_status
    unless current['status'].to_i == expected_status && category.to_i.positive? && current['itilcategories_id'].to_i == category.to_i
      raise JrcServiceDesk::Glpi::Error.new('ticket_status_unconfirmed', 409)
    end

    @attendance.update!(state: 'confirmed', remote_id: outcome.fetch('id'), error_code: nil)
  end

  def create(attributes, key)
    destination = @selection.slice('connection_id', 'connection_version').merge('entity_id' => route.fetch('entity_id'))
    receipt = prior_receipt(key) || @command.create(user_context: @identity, destination: destination, attributes: attributes,
      idempotency_key: key, planned_intake_status: attributes['status'] == 3)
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

  def confirm_completed_ticket(ticket)
    unless [5, 6].include?(ticket['status'].to_i) && ticket.fetch('id').to_s == @attendance.remote_id.to_s
      raise JrcServiceDesk::Glpi::Error.new('n3_status_changed', 409)
    end

    @attendance.update!(state: 'confirmed', error_code: nil)
  end

  def confirm_escalation!
    group = @selection.fetch('n3_group_id')
    return if assigned_group?(group)

    apply('ticket.assign', { '_groups_id_assign' => group }, "branef-resolution/#{@attendance.protocol}/escalate")
    raise JrcServiceDesk::Glpi::Error.new('n3_group_unconfirmed', 409) unless assigned_group?(group)
  end

  def assigned_group?(group)
    ticket_id = @reference.values.fetch('remote_id')
    with_client do |client|
      rows = client.collection("Ticket/#{ticket_id}/Group_Ticket/")
      rows.any? { |row| row['tickets_id'].to_s == ticket_id.to_s && row['type'].to_s == '2' && row['groups_id'].to_s == group.to_s }
    end
  end

  def expected_status
    @selection['intent'] == 'resolve' ? 5 : 3
  end

  def confirm_status
    current = read_ticket
    return current if current['status'].to_i == expected_status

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
    if (id = @selection['demand_id'])
      @demand = JrcServiceDesk::IntakeDemand.where(account_id: @conversation.account_id, conversation_id: @conversation.id).find(id)
      raise JrcServiceDesk::BranefResolution::IntakePending if %w[queued sending].include?(@demand.state)

      return inactivity_ticket if @demand.source_context['ura_inactivity']

      raise JrcServiceDesk::Glpi::Error.new('intake_requires_reconciliation', 409) unless @demand.remote_id

      mapping = JrcServiceDesk::Intake::Mapping.new(@demand)
      reference(@demand.remote_id, mapping.route.fetch('entity_id'))
      link_ticket!
      return read_ticket
    end
    if @attendance.remote_id && !@selection['reference_id']
      reference(@attendance.remote_id, route.fetch('entity_id'))
      return read_ticket
    end
    return unless (id = @selection['reference_id'])

    row = JrcServiceDesk::GlpiReference.where(account_id: @conversation.account_id, glpi_connection: @access.connection).find(id)
    reference(row.remote_id, row.entity_id)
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

  def creation_attributes
    selected = route
    config = JrcServiceDesk::IntakeConfiguration.find(@selection.fetch('configuration_id'))
    symbols = selected.slice(*JrcServiceDesk::Intake::Mapping::SELECTORS).symbolize_keys
    classified = JrcServiceDesk::Intake::Catalogue.new(config.catalogue).classify(**symbols)
    email = @selection.fetch('requester_email') { @conversation.contact.email }
    source = Struct.new(:normalized_input, :source_context, :intake_configuration, :contact_id).new(
      classified.merge('email' => email), @selection, config, @conversation.contact_id
    )
    mapping = JrcServiceDesk::Intake::Mapping.new(source)
    requester = requester_attributes(mapping, email)

    attributes = { 'name' => title(@selection.fetch('subject')), 'itilcategories_id' => selected.fetch('category_id'),
      'type' => selected['reason'] == 'bug' ? 1 : 2, 'urgency' => 3, 'impact' => 3 }.merge(mapping.creation_values, requester, 'status' => 3)
    technician = @access.glpi_user_id
    attributes['_users_id_assign'] = technician if technician && !@selection['n3_group_id']
    attributes
  end

  def requester_attributes(mapping, email)
    with_client do |client|
      mapping.validate_group!(@access, client, @selection['n3_group_id']) if @selection['n3_group_id']
      policy = mapping.route.fetch('requester_policy')
      mapping.preflight!(access: @access, client: client, resolve_requester: false)
      break { '_users_id_requester' => mapping.requester_id } if policy == 'mapped_contact'
      break { '_users_id_requester' => 0 } if email.blank? && policy == 'email_or_anonymous'

      JrcServiceDesk::Intake::Requester.new.resolve!(access: @access, client: client, entity_id: mapping.route.fetch('entity_id'),
        email: email, policy: policy)
    end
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
