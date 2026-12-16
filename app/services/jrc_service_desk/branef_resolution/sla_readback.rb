# frozen_string_literal: true

# GLPI may select an equivalent SLA from another entity through its own business rules.
# Read that selection only when the operator already has access; never assign it here.
class JrcServiceDesk::BranefResolution::SlaReadback
  IGNORED_FIELDS = %w[id entities_id is_recursive slms_id links date_creation date_mod comment].freeze
  PURPOSES = { 'slas_id_tto' => 'own', 'slas_id_ttr' => 'resolve' }.freeze
  UNITS = { 'hour' => 'hours', 'day' => 'days' }.freeze
  attr_reader :substitutions

  def initialize(access:, client:, command:)
    @access = access
    @client = client
    @command = command
    @substitutions = {}
  end

  def match?(field, expected, actual)
    return false unless eligible? && PURPOSES.key?(field) && expected.to_i.positive? && actual.to_i.positive?

    requested = read_sla(expected)
    applied = read_sla(actual)
    return false unless definition(requested) == definition(applied)

    terms, calendar = terms_for(requested)
    return false unless terms.fetch('duration').positive?

    validate!(requested, @command.entity_id, field, calendar, terms)
    validate!(applied, applied.fetch('entities_id'), field, calendar, terms)
    record(field, requested, applied, terms, calendar)
    true
  end

  private

  def terms_for(sla)
    slm = @client.get("SLM/#{JrcServiceDesk::Input.id(sla.fetch('slms_id'))}")
    calendar = JrcServiceDesk::Glpi::Identifiers.remote(slm.fetch('calendars_id'))
    terms = { 'duration' => Integer(sla.fetch('number_time').to_s, 10), 'unit' => UNITS.fetch(sla.fetch('definition_time')) }
    [terms, calendar]
  end

  def record(field, requested, applied, terms, calendar)
    @substitutions[field] = terms.merge('requested_id' => requested.fetch('id').to_i, 'applied_id' => applied.fetch('id').to_i,
                                        'applied_entity_id' => applied.fetch('entities_id').to_i,
                                        'purpose' => PURPOSES.fetch(field), 'calendar_id' => calendar)
  end

  def eligible?
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] == @command.account_id.to_s && @access.connection.primary_source? &&
      @command.operation == 'ticket.create' && branef_intake? &&
      @command.idempotency_key.match?(%r{\Abranef-resolution/JRC-\d+-\d+/(?:plan|resolve)/create\z})
  end

  def branef_intake?
    policy = @command.template_policy
    policy && (policy.fetch('planned_intake_status', false) || policy.fetch('branef_new', false))
  end

  def read_sla(id)
    row = @client.get("SLA/#{JrcServiceDesk::Input.id(id)}")
    raise JrcServiceDesk::Glpi::Error, 'invalid_response' unless row['id'].to_s == id.to_s

    row
  end

  def definition(row)
    row.except(*IGNORED_FIELDS).transform_values(&:to_s)
  end

  def validate!(sla, entity, field, calendar, terms)
    entity = JrcServiceDesk::Glpi::Identifiers.remote(entity)
    unit = @access.context.unit_scope.find_by(id: @access.unit_for(entity))
    raise Pundit::NotAuthorizedError unless @access.context.operational_unit_allowed?(unit)

    mapping = { 'id' => sla.fetch('id'), 'purpose' => PURPOSES.fetch(field), 'calendar_id' => calendar }
    JrcServiceDesk::Glpi::IntakeSla.new.validate!(access: @access, client: @client, entity_id: entity, mapping: mapping, expected: terms)
  end
end
