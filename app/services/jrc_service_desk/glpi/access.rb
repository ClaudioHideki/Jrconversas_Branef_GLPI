# frozen_string_literal: true

class JrcServiceDesk::Glpi::Access
  QUEUE_READ_RELATIONS = %w[followups solutions actors actor_groups].freeze
  QUEUE_READ_SETTING = 'glpi_queue_readers'

  attr_reader :context, :connection

  def self.ticket_reader(user_context)
    new(user_context, true)
  end

  def initialize(user_context, allow_queue_reads = false)
    @context = JrcServiceDesk::OperationalContext.new(user_context)
    can_read = queue_read_only? ? allow_queue_reads : context.capability?(:tickets_view)
    raise Pundit::NotAuthorizedError unless can_read

    @connection = JrcServiceDesk::GlpiConnection.find_by(account_id: context.account.id)
  end

  def ready!
    raise JrcServiceDesk::Glpi::Error.new('not_configured', 422) unless connection&.enabled?
    raise Pundit::NotAuthorizedError if mappings.empty? || (!all_tickets? && glpi_user_id.nil?)

    self
  end

  def mappings
    return [] unless connection

    units = context.unit_scope.pluck(:id)
    entities = queue_read_scope.fetch('entity_ids', []) if queue_read_only?
    connection.entity_mappings.select do |row|
      unit_id = JrcServiceDesk::Input.id(row.fetch('unit_id'))
      entity_id = JrcServiceDesk::Glpi::Identifiers.remote(row.fetch('entity_id'))
      units.include?(unit_id) && !context.supervision_access.restricted?(unit_id) && (!entities || entities.include?(entity_id))
    end
  end

  def entity_ids
    mappings.map { |row| JrcServiceDesk::Glpi::Identifiers.remote(row.fetch('entity_id')) }
  end

  def unit_for(entity)
    row = mappings.find { |item| JrcServiceDesk::Glpi::Identifiers.remote(item.fetch('entity_id')) == entity }
    raise Pundit::NotAuthorizedError unless row

    JrcServiceDesk::Input.id(row.fetch('unit_id'))
  end

  def glpi_user_id
    row = connection&.user_mappings&.find { |item| JrcServiceDesk::Input.id(item.fetch('account_user_id')) == context.account_user.id }
    row && JrcServiceDesk::Input.id(row.fetch('glpi_user_id'))
  end

  def all_tickets?
    !queue_read_only? && context.capability?(:tickets_view_all)
  end

  def queue_read_only?
    context.capability?(:glpi_queue_read)
  end

  def queue_group_id
    queue_read_scope.fetch('group_id')
  end

  def authorize_ticket!(client, ticket)
    unit_for(JrcServiceDesk::Glpi::Identifiers.remote(ticket.fetch('entities_id')))
    return if all_tickets?

    id = JrcServiceDesk::Input.id(ticket.fetch('id'))
    return authorize_queue_ticket!(client, id) if queue_read_only?

    actors = client.collection("Ticket/#{id}/Ticket_User/")
    authorized = actors.any? do |actor|
      raise Pundit::NotAuthorizedError unless actor['tickets_id'].to_s == id.to_s

      actor['users_id'].to_s == glpi_user_id.to_s && [1, 2].include?(actor['type'].to_i)
    end
    return if !authorized && JrcServiceDesk::BranefResolution::EscalationReceipt.allowed?(self, client, ticket)

    raise Pundit::NotAuthorizedError unless authorized
  end

  private

  def authorize_queue_ticket!(client, ticket_id)
    assigned = client.collection("Ticket/#{ticket_id}/Group_Ticket/").any? do |row|
      row['tickets_id'].to_s == ticket_id.to_s && row['type'].to_s == '2' && row['groups_id'].to_s == queue_group_id.to_s
    end
    raise Pundit::NotAuthorizedError unless assigned
  end

  def queue_read_scope
    @queue_read_scope ||= begin
      readers = context.account.custom_attributes&.fetch(QUEUE_READ_SETTING, nil)
      raise ArgumentError unless readers.is_a?(Hash)

      reader = readers.fetch(context.account_user.id.to_s)
      scope = JrcServiceDesk::Input.attributes(reader, %w[connection_id entity_ids group_id])
      raise ArgumentError unless JrcServiceDesk::Input.id(scope.fetch('connection_id')) == connection.id

      entities = scope.fetch('entity_ids')
      raise ArgumentError unless entities.is_a?(Array) && entities.size.between?(1, 500)

      { 'entity_ids' => entities.map { |id| JrcServiceDesk::Glpi::Identifiers.remote(id) }.uniq,
        'group_id' => JrcServiceDesk::Input.id(scope.fetch('group_id')) }
    rescue ArgumentError, KeyError
      {}
    end
  end
end
