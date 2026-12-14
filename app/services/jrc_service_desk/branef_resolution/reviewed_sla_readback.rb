# frozen_string_literal: true

# A review is tied to one durable command; new creations still require the ordinary SLA confirmation.
class JrcServiceDesk::BranefResolution::ReviewedSlaReadback
  attr_reader :confirmation

  def initialize(access:, client:, command:, row:)
    @access = access
    @client = client
    @command = command
    @row = row
  end

  def match?(field, expected, actual)
    review = @command.result['source_sla_review']
    return false unless review && eligible?(review)

    selection = review.fetch('fields')[field]
    return false unless matching_selection?(selection, expected, actual)

    purpose = JrcServiceDesk::BranefResolution::SlaReadback::PURPOSES.fetch(field)
    definitions = JrcServiceDesk::BranefResolution::SourceSlaDefinition.new(@access, @client)
    valid = definitions.read(expected, purpose) == selection.fetch('requested_definition') &&
            definitions.read(actual, purpose) == selection.fetch('applied_definition')
    return false unless valid

    @confirmation = review
    true
  end

  private

  def eligible?(review)
    selected_command? && matching_command?(review) && review.fetch('ticket').all? { |field, value| @row[field].to_s == value.to_s }
  end

  def matching_selection?(selection, expected, actual)
    selection && selection['requested_id'].to_s == expected.to_s && selection['applied_id'].to_s == actual.to_s
  end

  def selected_command?
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] == @command.account_id.to_s && @access.connection.primary_source? &&
      @command.operation == 'ticket.create' && @command.template_policy&.fetch('planned_intake_status', false) &&
      @command.idempotency_key.match?(%r{\Abranef-resolution/JRC-\d+-\d+/plan/create\z})
  end

  def matching_command?(review)
    review['basis'] == 'reviewed_source_selection' && review['command_id'] == @command.id &&
      review['remote_id'].to_s == @command.remote_id.to_s && @row['id'].to_s == @command.remote_id.to_s &&
      review['fingerprint'] == @command.fingerprint && review['connection_version'] == @command.connection_version
  end
end
