# frozen_string_literal: true

# Explicit administrative review of one already-written command. No GLPI write occurs here.
class JrcServiceDesk::BranefResolution::SlaReview
  TICKET_FIELDS = %w[entities_id itilcategories_id type priority requesttypes_id slas_id_tto slas_id_ttr].freeze

  def initialize(access:, reviewer:, command:, protocol:, reference_ids:)
    @access = access
    @reviewer = reviewer
    @command = command
    @protocol = protocol
    @reference_ids = reference_ids.map { |id| JrcServiceDesk::Input.id(id) }
  end

  def call!
    @command.with_lock do
      authorize!
      JrcServiceDesk::Glpi::Client.new(@access.connection).session do |client|
        ticket = ticket!(client, @command.remote_id, @access)
        verify_references!(client, ticket)
        receipt = receipt(client, ticket)
        @command.update!(result: @command.result.merge('source_sla_review' => receipt))
      end
    end
    @command
  end

  private

  def authorize!
    @access = JrcServiceDesk::Glpi::Execute.new.fresh_access(@access, @command.connection_version)
    @reviewer = JrcServiceDesk::Glpi::Execute.new.fresh_access(@reviewer)
    raise Pundit::NotAuthorizedError unless selected_source? && same_operator? && administrative_reviewer?
    raise ArgumentError, 'source_sla_review_not_eligible' unless eligible_command? && matching_protocol?
    raise ArgumentError, 'three_distinct_references_required' unless distinct_references?
  end

  def selected_source?
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] == @command.account_id.to_s && @access.connection.primary_source?
  end

  def same_operator?
    @command.account_id == @access.context.account.id && @command.account_user_id == @access.context.account_user.id &&
      @command.glpi_connection_id == @access.connection.id
  end

  def administrative_reviewer?
    @reviewer.connection.id == @access.connection.id && @reviewer.context.account.id == @command.account_id &&
      @reviewer.context.administrator?
  end

  def eligible_command?
    @command.state == 'indeterminate' && @command.error_code == 'write_not_confirmed' && @command.remote_id.to_i.positive? &&
      @command.operation == 'ticket.create' && @command.template_policy&.fetch('planned_intake_status', false)
  end

  def matching_protocol?
    @protocol.match?(/\AJRC-\d+-\d+\z/) && @command.idempotency_key == "branef-resolution/#{@protocol}/plan/create"
  end

  def distinct_references?
    @reference_ids.uniq.size == @reference_ids.size && @reference_ids.size.between?(3, 10) && @reference_ids.exclude?(@command.remote_id)
  end

  def ticket!(client, id, access)
    row = client.get("Ticket/#{id}")
    raise ArgumentError unless row.fetch('id').to_s == id.to_s && [nil, 0, '0', false].include?(row['is_deleted'])

    access.authorize_ticket!(client, row)
    row
  end

  def verify_references!(client, ticket)
    correlated = JrcServiceDesk::Glpi::Normalize.text(ticket['content']).include?(@command.correlation_marker)
    raise ArgumentError, 'uncorrelated_source_ticket' unless correlated

    @reference_ids.each do |id|
      reference = ticket!(client, id, @reviewer)
      matched = TICKET_FIELDS.all? { |field| reference[field].to_s == ticket[field].to_s }
      raise ArgumentError, 'source_sla_reference_mismatch' unless matched
    end
  end

  def receipt(client, ticket)
    fields = reviewed_fields(client, ticket)
    raise ArgumentError, 'source_sla_review_has_no_selection' if fields.empty?

    { 'basis' => 'reviewed_source_selection', 'command_id' => @command.id, 'fingerprint' => @command.fingerprint,
      'remote_id' => @command.remote_id, 'connection_version' => @command.connection_version,
      'reviewer_account_user_id' => @reviewer.context.account_user.id, 'reviewed_at' => Time.current.iso8601(6),
      'reference_ids' => @reference_ids, 'ticket' => ticket.slice(*TICKET_FIELDS), 'fields' => fields }
  end

  def reviewed_fields(client, ticket)
    definition = JrcServiceDesk::BranefResolution::SourceSlaDefinition.new(@access, client)
    JrcServiceDesk::BranefResolution::SlaReadback::PURPOSES.filter_map do |field, purpose|
      requested = @command.request_payload[field]
      applied = ticket[field]
      next if requested.to_i.zero? || requested.to_s == applied.to_s

      [field, { 'requested_id' => requested.to_i, 'applied_id' => applied.to_i,
                'requested_definition' => definition.read(requested, purpose), 'applied_definition' => definition.read(applied, purpose) }]
    end.to_h
  end
end
