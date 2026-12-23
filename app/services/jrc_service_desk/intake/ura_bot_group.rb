# frozen_string_literal: true

# Only UraInactivity uses this destination, after its account, inbox and configuration checks.
class JrcServiceDesk::Intake::UraBotGroup
  attr_reader :id

  def self.configured
    new(JrcServiceDesk::Input.id(ENV.fetch('BRANEF_GLPI_BOT_GROUP_ID'))) if ENV.key?('BRANEF_GLPI_BOT_GROUP_ID')
  end

  def initialize(id)
    @id = id
  end

  def verify_destination!(client, entity)
    group = client.get("Group/#{id}")
    return if group['id'].to_s == id.to_s && group['name'].to_s.strip.casecmp?('BOT') &&
              group['entities_id'].to_s == entity.to_s && [1, '1', true].include?(group['is_assign']) &&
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
