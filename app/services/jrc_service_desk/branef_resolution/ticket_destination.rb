# frozen_string_literal: true

module JrcServiceDesk::BranefResolution::TicketDestination
  def reconcile_n3
    stamp = @attendance.updated_at
    return unless recoverable_n3? && verified_creation? && destination_matches?

    @conversation.with_lock do
      @attendance.lock!
      next unless @attendance.updated_at == stamp && recoverable_n3?

      authorize!
      @attendance.update!(state: 'confirmed', error_code: nil)
      JrcServiceDesk::BranefResolution::TicketCycle.finish(@attendance, @conversation)
    end
  end

  private

  def recoverable_n3?
    @attendance.state == 'needs_attention' && @attendance.error_code == 'n3_group_unconfirmed' &&
      (@attendance.closed_at.nil? || @attendance.resolution['ticket_continues'] == true) && @attendance.resolution['intent'] == 'plan' &&
      @attendance.resolution['n3_group_id'].to_s == ENV.fetch('BRANEF_GLPI_N3_GROUP_ID')
  end

  def verified_creation?
    receipt = prior_receipt("branef-resolution/#{@attendance.protocol}/plan/create")
    receipt && receipt[:state] == 'succeeded' && receipt[:remote_id].to_s == @attendance.remote_id.to_s
  end

  def destination_matches?
    target = linked_reference!
    return false unless target.entity_id.to_s == route.fetch('entity_id').to_s

    @reference = JrcServiceDesk::Glpi::Reference.new('account_id' => @conversation.account_id, 'connection_id' => @access.connection.id,
      'itemtype' => 'Ticket', 'remote_id' => target.remote_id, 'entity_id' => target.entity_id)
    ticket = read_ticket
    ticket['id'].to_s == target.remote_id.to_s && ticket['status'].to_i == expected_status &&
      ticket['name'].to_s.start_with?("[#{@attendance.protocol}] ") &&
      ticket['itilcategories_id'].to_s == route.fetch('category_id').to_s && assigned_group?(@selection.fetch('n3_group_id'))
  end

  def confirm_completed_ticket(ticket)
    unless [5, 6].include?(ticket['status'].to_i) && ticket.fetch('id').to_s == @attendance.remote_id.to_s
      raise JrcServiceDesk::Glpi::Error.new('n3_status_changed', 409)
    end

    @attendance.update!(state: 'confirmed', error_code: nil)
  end

  def verify_escalation!(ticket)
    confirm_escalation!
    finalize_new_escalation if ticket.nil? && expected_status == 1
  end

  def confirm_escalation!
    group = @selection.fetch('n3_group_id')
    return if assigned_group?(group)

    # Preserve the initial support group. GLPI can ignore a Ticket PATCH for assigned groups.
    apply('group.create', { 'groups_id' => group, 'type' => 2 }, "branef-resolution/#{@attendance.protocol}/escalate")
    raise JrcServiceDesk::Glpi::Error.new('n3_group_unconfirmed', 409) unless assigned_group?(group)
  end

  def finalize_new_escalation
    ticket = read_ticket
    if ticket['status'].to_i == 2
      restore_new_status(ticket)
    end
    return if assigned_group?(@selection.fetch('n3_group_id'))

    raise JrcServiceDesk::Glpi::Error.new('n3_group_unconfirmed', 409)
  end

  def restore_new_status(ticket)
    prefix = "branef-resolution/#{@attendance.protocol}/plan"
    creation = prior_receipt("#{prefix}/create")
    safe = creation && creation[:state] == 'succeeded' && creation[:remote_id].to_s == ticket['id'].to_s &&
           creation[:technical_user_id].to_s == ticket['users_id_lastupdater'].to_s &&
           Time.iso8601(creation.fetch(:updated_at)) >= 2.minutes.ago && ticket['date_mod'].present? &&
           ticket['itilcategories_id'].to_s == route.fetch('category_id').to_s &&
           ticket['name'].to_s.start_with?("[#{@attendance.protocol}] ")
    raise JrcServiceDesk::Glpi::Error.new('n3_status_changed', 409) unless safe

    key = "#{prefix}/new"
    receipt = prior_receipt(key) || @command.call(user_context: @identity, reference: @reference.values, operation: 'ticket.branef_new',
      attributes: {}, idempotency_key: key, expected_version: ticket.fetch('date_mod'))
    verify_receipt!(receipt)
  end

  def assigned_group?(group)
    ticket_id = @reference.values.fetch('remote_id')
    with_client do |client|
      rows = client.collection("Ticket/#{ticket_id}/Group_Ticket/")
      rows.any? { |row| row['tickets_id'].to_s == ticket_id.to_s && row['type'].to_s == '2' && row['groups_id'].to_s == group.to_s }
    end
  end

  def linked_reference!
    row = @conversation.account.id
    target = JrcServiceDesk::GlpiReference.find_by!(account_id: row, glpi_connection: @access.connection,
      itemtype: 'Ticket', remote_id: @attendance.remote_id)
    JrcServiceDesk::GlpiReferenceLink.find_by!(conversation: @conversation, glpi_reference: target)
    target
  end

  def linked_ticket!
    target = linked_reference!
    reference(target.remote_id, target.entity_id)
    read_ticket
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
    if @selection['opening_status'] == 1
      attributes.merge!('_groups_id_assign' => @selection.fetch('n3_group_id'), 'status' => 1)
    end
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
end
