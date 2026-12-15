# frozen_string_literal: true

module JrcServiceDesk::BranefResolution::TicketDestination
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

    # Preserve the initial support group. GLPI can ignore a Ticket PATCH for assigned groups.
    apply('group.create', { 'groups_id' => group, 'type' => 2 }, "branef-resolution/#{@attendance.protocol}/escalate")
    raise JrcServiceDesk::Glpi::Error.new('n3_group_unconfirmed', 409) unless assigned_group?(group)
  end

  def assigned_group?(group)
    ticket_id = @reference.values.fetch('remote_id')
    with_client do |client|
      rows = client.collection("Ticket/#{ticket_id}/Group_Ticket/")
      rows.any? { |row| row['tickets_id'].to_s == ticket_id.to_s && row['type'].to_s == '2' && row['groups_id'].to_s == group.to_s }
    end
  end

  def linked_ticket!
    row = @conversation.account.id
    target = JrcServiceDesk::GlpiReference.find_by!(account_id: row, glpi_connection: @access.connection,
      itemtype: 'Ticket', remote_id: @attendance.remote_id)
    JrcServiceDesk::GlpiReferenceLink.find_by!(conversation: @conversation, glpi_reference: target)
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
