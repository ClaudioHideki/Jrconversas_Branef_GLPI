# frozen_string_literal: true

# A human may authorize a previously unsent handoff under their own identity.
# The original automation, credential, route, episode and receipt remain pinned.
class JrcServiceDesk::Intake::HandoffRecovery
  attr_reader :expected_status

  def initialize(demand, operator_context, marker, expected_status)
    @demand = demand
    @operator_context = operator_context
    @marker = marker
    @expected_status = expected_status
    valid_marker = marker.is_a?(String) && marker.match?(/\A[A-Za-z0-9][A-Za-z0-9 _.-]{10,98}[A-Za-z0-9]\z/)
    raise ArgumentError unless expected_status == 3 && valid_marker && demand.normalized_input.fetch('description').include?(marker)
  end

  def identity!
    context = JrcServiceDesk::OperationalContext.new(@operator_context)
    valid = active_operator?(context) && %i[tickets_view_all conversations_link tasks_manage].all? { |action| context.capability?(action) }
    raise Pundit::NotAuthorizedError unless valid

    context.to_h
  end

  def replay?(access)
    prior = @demand.delivery_receipts['recovery']
    return false unless prior
    unless prior['account_user_id'] == access.context.account_user.id && prior['marker_sha256'] == marker_digest &&
           prior['expected_status'] == expected_status
      raise JrcServiceDesk::IdempotencyConflict
    end

    true
  end

  def verify_local!
    raise JrcServiceDesk::Glpi::Error.new('intake_recovery_not_eligible', 409) unless unsent_rejected_handoff?

    command_key = "intake/#{@demand.episode_key}/ticket"
    prior = JrcServiceDesk::GlpiCommand.exists?(account_id: @demand.account_id, idempotency_key: command_key)
    linked = JrcServiceDesk::GlpiReferenceLink.exists?(account_id: @demand.account_id, conversation_id: @demand.conversation_id)
    raise JrcServiceDesk::Glpi::Error.new('intake_recovery_already_attempted', 409) if prior || linked
  end

  def verify_source!(client, entity_id)
    unless reads_all_tickets?(client) && active_entity?(client, entity_id)
      raise JrcServiceDesk::Glpi::Error.new('intake_recovery_scope_unverified', 409)
    end

    field_id = content_search_field!(client)
    [0, 1].each { |deleted| verify_absence!(client, entity_id, field_id, deleted) }
  end

  def receipt(access)
    { 'account_user_id' => access.context.account_user.id, 'original_account_user_id' => @demand.account_user_id,
      'handoff_operation_id' => @demand.source_context.fetch('handoff_operation_id'), 'original_error' => @demand.error_code,
      'expected_status' => expected_status, 'marker_sha256' => marker_digest, 'checked_at' => Time.current.iso8601(6),
      'active_matches' => 0, 'deleted_matches' => 0 }
  end

  private

  def marker_digest = Digest::SHA256.hexdigest(@marker)

  def active_operator?(context)
    context.account&.id == @demand.account_id && context.administrator? && context.account.active? &&
      context.user.active_for_authentication? && context.user.confirmed?
  end

  def unsent_rejected_handoff?
    @demand.state == 'rejected' && @demand.error_code == 'intake_not_authorized' && @demand.remote_id.nil? &&
      @demand.delivery_receipts.empty? && @demand.lifecycle_state == 'active' && @demand.source_context['handoff_operation_id'].present?
  end

  # GLPI 10 Ticket::READALL. A limited requester search cannot establish absence.
  def reads_all_tickets?(client)
    profile = client.get('getActiveProfile/').fetch('active_profile')
    rights = profile.fetch('ticket') if profile.is_a?(Hash)
    rights.to_s.match?(/\A\d+\z/) && rights.to_i.anybits?(1024)
  end

  def active_entity?(client, entity_id)
    entities = client.get('getActiveEntities/').fetch('active_entity').fetch('active_entities')
    entities.is_a?(Array) && entities.any? { |row| row.is_a?(Hash) && row['id'].to_s == entity_id.to_s }
  end

  def content_search_field!(client)
    field = client.get('listSearchOptions/Ticket/').find do |id, option|
      id.to_s.match?(/\A[1-9]\d*\z/) && option.is_a?(Hash) && option.values_at('table', 'field') == %w[glpi_tickets content]
    end
    raise JrcServiceDesk::Glpi::Error.new('intake_recovery_scope_unverified', 409) unless field

    field.first
  end

  def verify_absence!(client, entity_id, field, deleted)
    criteria = [{ 'field' => 80, 'searchtype' => 'equals', 'value' => entity_id },
                { 'link' => 'AND', 'field' => field.to_i, 'searchtype' => 'contains', 'value' => @marker }]
    result = client.get('search/Ticket/', 'criteria' => criteria, 'forcedisplay' => [2], 'range' => '0-0', 'is_deleted' => deleted)
    unless result.is_a?(Hash) && result['totalcount'].to_s.match?(/\A(?:0|[1-9]\d*)\z/)
      raise JrcServiceDesk::Glpi::Error.new('intake_recovery_scope_unverified', 409)
    end
    return if result['totalcount'].to_s == '0' && [[], {}].include?(result.fetch('data', []))

    raise JrcServiceDesk::Glpi::Error.new('intake_recovery_remote_match', 409)
  end
end
