# frozen_string_literal: true

class JrcServiceDesk::BranefResolution::Permission
  def self.access!(identity)
    access = JrcServiceDesk::Glpi::Access.new(identity).ready!
    allowed = access.connection.primary_source? && access.context.capability?(:conversations_link) &&
              access.context.capability?(:tickets_create) && access.mappings.any? { |row| entity_allowed?(access, row.fetch('entity_id').to_i) }
    raise Pundit::NotAuthorizedError unless allowed

    access
  end

  def self.entity_allowed?(access, entity_id)
    unit = access.context.unit_scope.find_by(id: access.unit_for(entity_id))
    access.context.operational_unit_allowed?(unit)
  end
end
