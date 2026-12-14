# frozen_string_literal: true

# A stable snapshot of the actual GLPI SLA and SLM, validated with native scope rules.
class JrcServiceDesk::BranefResolution::SourceSlaDefinition
  VOLATILE_FIELDS = %w[links date_creation date_mod comment].freeze
  UNITS = { 'hour' => 'hours', 'day' => 'days' }.freeze

  def initialize(access, client)
    @access = access
    @client = client
  end

  def read(id, purpose)
    sla = @client.get("SLA/#{JrcServiceDesk::Input.id(id)}")
    slm = @client.get("SLM/#{JrcServiceDesk::Input.id(sla.fetch('slms_id'))}")
    entity = JrcServiceDesk::Glpi::Identifiers.remote(sla.fetch('entities_id'))
    unit = @access.context.unit_scope.find_by(id: @access.unit_for(entity))
    raise Pundit::NotAuthorizedError unless @access.context.operational_unit_allowed?(unit)

    validate!(sla, slm, entity, id, purpose)
    { 'sla' => sla.except(*VOLATILE_FIELDS), 'slm' => slm.except(*VOLATILE_FIELDS) }
  end

  private

  def validate!(sla, slm, entity, id, purpose)
    terms = { 'duration' => Integer(sla.fetch('number_time').to_s, 10), 'unit' => UNITS.fetch(sla.fetch('definition_time')) }
    raise ArgumentError unless terms.fetch('duration').positive?

    mapping = { 'id' => id, 'purpose' => purpose, 'calendar_id' => slm.fetch('calendars_id') }
    JrcServiceDesk::Glpi::IntakeSla.new.validate!(access: @access, client: @client, entity_id: entity, mapping: mapping, expected: terms)
  end
end
