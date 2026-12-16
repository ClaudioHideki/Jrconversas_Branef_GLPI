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
    if promoted_assignment?(field, expected, actual)
      @assignment_transition = { 'requested_status' => 1, 'applied_status' => 2 }
      return true
    end

    @slas.match?(field, expected, actual) || @reviewed.match?(field, expected, actual) || @ura.match?(field, expected, @row)
  end

  def confirmations
    result = {}
    result['source_sla_review'] = @reviewed.confirmation if @reviewed.confirmation
    result['source_sla_substitutions'] = @slas.substitutions if @slas.substitutions.present?
    result['source_status_transition'] = @ura.transition if @ura.transition
    result['source_status_transition'] = @assignment_transition if @assignment_transition
    result
  end

  private

  def promoted_assignment?(field, expected, actual)
    field == 'status' && expected.to_s == '1' && actual.to_s == '2' && @command.template_policy&.fetch('branef_new', false)
  end
end
