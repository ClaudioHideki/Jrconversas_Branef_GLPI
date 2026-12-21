# frozen_string_literal: true

module JrcServiceDesk::Glpi::ClosedTicketReuse
  # Never renew observed_at on reuse. The next collection after 24h must
  # revalidate the detail and Ticket_User even if GLPI reports no changes.
  def self.allowed?(snapshot, item, entity:, unit:, version:, now:)
    return false unless snapshot.active && snapshot.connection_version == version && snapshot.entity_id == entity && snapshot.unit_id == unit
    return false unless snapshot.observed_at && snapshot.observed_at <= now && snapshot.observed_at > now - 86_400
    return false unless item['status'].to_s == '6' && item['id'].to_s == snapshot.remote_id.to_s

    previous = snapshot.payload
    return false unless previous.is_a?(Hash) && previous['actor_scope_available'] == true && previous['entities_id'].to_s == entity.to_s
    return false unless item['updated_at'].to_s.match?(/\A\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\z/) && item['updated_at'] == previous['date_mod']

    item.all? { |key, value| previous.key?(key) && previous[key].to_s == value.to_s }
  end
end
