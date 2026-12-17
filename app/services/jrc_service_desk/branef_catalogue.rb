# frozen_string_literal: true

module JrcServiceDesk::BranefCatalogue
  def self.retired?(row)
    row.values_at('name', 'completename').any? { |value| value.to_s.match?(/\b(?:pgls|pgsl)\b/i) }
  end

  def self.enabled?(access)
    JrcServiceDesk::BranefAttendance.enabled_for_account?(access.context.account.id)
  end

  def self.retired_entities(entities)
    entities.select { |row| retired?(row) }.map { |row| row.fetch('id').to_s }
  end
end
