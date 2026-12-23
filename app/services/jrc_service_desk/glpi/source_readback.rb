# frozen_string_literal: true

class JrcServiceDesk::Glpi::SourceReadback
  def initialize(access:, client:, command:, row:)
    @row = row
    @command = command
    @reviewed = JrcServiceDesk::BranefResolution::ReviewedSlaReadback.new(access: access, client: client, command: command, row: row)
    @slas = JrcServiceDesk::BranefResolution::SlaReadback.new(access: access, client: client, command: command)
    @ura = JrcServiceDesk::Intake::UraStatusReadback.new(access: access, client: client, command: command)
  end

  def match?(field, expected, actual)
    if deferred_n3?(field, expected)
      @deferred_group = expected
      return true
    end

    if promoted_assignment?(field, expected, actual)
      @assignment_transition = { 'requested_status' => 1, 'applied_status' => 2 }
      return true
    end

    @slas.match?(field, expected, actual) || @reviewed.match?(field, expected, actual) || @ura.match?(field, expected, @row)
  end

  def confirmations
    result = {}
    result['pending_n3_group_id'] = @deferred_group if @deferred_group
    result['source_sla_review'] = @reviewed.confirmation if @reviewed.confirmation
    result['source_sla_substitutions'] = @slas.substitutions if @slas.substitutions.present?
    result['source_status_transition'] = @ura.transition if @ura.transition
    result['ura_default_assignment'] = @ura.default_assignment if @ura.default_assignment
    result['source_status_transition'] = @assignment_transition if @assignment_transition
    result
  end

  private

  # A creation receipt is not the final assignment receipt. The Branef
  # workflow verifies the actor again and uses a separate durable group command.
  def deferred_n3?(field, expected)
    return false unless field == '_groups_id_assign' && @command.template_policy&.fetch('branef_new', false)
    return false unless new_n3_creation?

    %w[1 2].include?(@row['status'].to_s) && expected.to_i.positive? && expected.to_s == ENV['BRANEF_GLPI_N3_GROUP_ID']
  end

  def new_n3_creation?
    @command.operation == 'ticket.create' && @command.request_payload['status'] == 1 &&
      @command.idempotency_key.match?(%r{\Abranef-resolution/JRC-\d+-\d+/plan/create\z})
  end

  def promoted_assignment?(field, expected, actual)
    field == 'status' && expected.to_s == '1' && actual.to_s == '2' && @command.template_policy&.fetch('branef_new', false)
  end
end
