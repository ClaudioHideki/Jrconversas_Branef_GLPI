# frozen_string_literal: true

# Only UraInactivity uses this destination, after its account, inbox and configuration checks.
class JrcServiceDesk::Intake::UraBotGroup
  attr_reader :id

  def self.configured
    new(JrcServiceDesk::Input.id(ENV.fetch('BRANEF_GLPI_BOT_GROUP_ID'))) if ENV.key?('BRANEF_GLPI_BOT_GROUP_ID')
  end

  def self.template_version!(access, route, group)
    JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      group&.verify_destination!(client, route.fetch('entity_id'))
      filters = route.slice('entity_id', 'type', 'category_id')
      form = JrcServiceDesk::Glpi::TicketForm.new.call(access: access, client: client, filters: filters)
      omitted = %w[slas_id_tto slas_id_ttr]
      omitted << '_groups_id_assign' unless group
      omitted << 'itilcategories_id' if unclassified_template?(form, route)
      if !form.fetch(:supported) || form.fetch(:required).intersect?(omitted)
        raise JrcServiceDesk::Glpi::Error.new('ura_template_requires_classification', 422)
      end

      form.fetch(:version)
    end
  end

  def self.unclassified_template?(form, route)
    !route['category_id'] && !form.fetch(:predefined).fetch('itilcategories_id', 0).to_i.positive?
  end

  def initialize(id)
    @id = id
  end

  def self.applies?(client, group, entity)
    parent = group['entities_id'].to_s
    return true if parent == '0' && entity.to_s == '0'
    return false unless parent.match?(/\A[1-9]\d*\z/)
    return true if parent == entity.to_s
    return false unless [1, '1', true].include?(group['is_recursive'])

    ancestor?(client, entity.to_s, parent)
  end

  def self.ancestor?(client, current, parent)
    seen = []
    5.times do
      return false if seen.include?(current) || !current.match?(/\A[1-9]\d*\z/)

      seen << current
      row = client.get("Entity/#{current}")
      return false if row['id'].to_s != current || [1, '1', true].include?(row['is_deleted'])

      current = row['entities_id'].to_s
      return true if parent == current
    end
    false
  end
  private_class_method :ancestor?

  def verify_destination!(client, entity)
    group = client.get("Group/#{id}")
    return if group['id'].to_s == id.to_s && group['name'].to_s.strip.casecmp?('BOT') &&
              self.class.applies?(client, group, entity) && [1, '1', true].include?(group['is_assign']) &&
              [1, '1', true].exclude?(group['is_deleted'])

    raise JrcServiceDesk::Glpi::Error.new('ura_bot_group_invalid', 422)
  end

  def verify_assignment!(client, ticket_id)
    links = client.collection("Ticket/#{ticket_id}/Group_Ticket/").to_a
    assigned = links.select { |row| row['type'].to_s == '2' }
    return if assigned.any? && assigned.all? { |row| row['tickets_id'].to_s == ticket_id.to_s && row['groups_id'].to_s == id.to_s }

    raise JrcServiceDesk::Glpi::Error.new('ura_bot_assignment_unconfirmed', 409)
  end
end
