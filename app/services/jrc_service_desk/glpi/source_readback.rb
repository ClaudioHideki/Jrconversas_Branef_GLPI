# frozen_string_literal: true

class JrcServiceDesk::Glpi::SourceReadback
  def initialize(access:, client:, command:, row:)
    @row = row
    @reviewed = JrcServiceDesk::BranefResolution::ReviewedSlaReadback.new(access: access, client: client, command: command, row: row)
    @slas = JrcServiceDesk::BranefResolution::SlaReadback.new(access: access, client: client, command: command)
    @ura = JrcServiceDesk::Intake::UraStatusReadback.new(access: access, client: client, command: command)
  end

  def match?(field, expected, actual)
    @slas.match?(field, expected, actual) || @reviewed.match?(field, expected, actual) || @ura.match?(field, expected, @row)
  end

  def confirmations
    result = {}
    result['source_sla_review'] = @reviewed.confirmation if @reviewed.confirmation
    result['source_sla_substitutions'] = @slas.substitutions if @slas.substitutions.present?
    result['source_status_transition'] = @ura.transition if @ura.transition
    result
  end
end
