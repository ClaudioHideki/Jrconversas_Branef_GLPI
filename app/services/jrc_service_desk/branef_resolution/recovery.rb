# frozen_string_literal: true

# Recovery applies only before any command existed. Uncertain sends keep their
# original reconciliation path and can never be turned into a fresh creation.
class JrcServiceDesk::BranefResolution::Recovery
  def initialize(attendance, identity)
    @attendance = attendance
    @identity = identity
  end

  def prepare!
    return JrcServiceDesk::BranefResolution::WrittenRecovery.new(@attendance, @identity).call! if
      JrcServiceDesk::BranefResolution::WrittenRecovery.applicable?(@attendance)

    return unless @attendance.state == 'needs_attention' && @attendance.error_code == 'forbidden'

    access = JrcServiceDesk::BranefResolution::Permission.access!(@identity)
    verify_local!(access)
    JrcServiceDesk::Glpi::Client.new(access.connection).session { |client| verify_source!(client) }
    @attendance.assign_attributes(state: 'open', error_code: nil, resolution: @attendance.resolution.merge('recovery' => receipt(access)))
  end

  private

  def verify_local!(access)
    return if eligible_local?(access) && !attempted?(access) && !linked?(access)

    raise JrcServiceDesk::Glpi::Error.new('resolution_recovery_requires_reconciliation', 409)
  end

  def eligible_local?(access)
    @attendance.conversation.account_id == access.context.account.id && @attendance.closed_at.nil? &&
      @attendance.resolution['intent'] == 'plan' && @attendance.remote_id.nil?
  end

  def attempted?(access)
    key = "branef-resolution/#{@attendance.protocol}/%"
    JrcServiceDesk::GlpiCommand.where(account_id: access.context.account.id).exists?(['idempotency_key LIKE ?', key])
  end

  def linked?(access)
    scope = { account_id: access.context.account.id, conversation_id: @attendance.conversation_id }
    since = @attendance.conversation.messages.find(@attendance.first_message_id).created_at
    [JrcServiceDesk::GlpiReferenceLink, JrcServiceDesk::IntakeDemand].any? { |model| model.where(scope).exists?(created_at: since..) }
  end

  def receipt(access)
    { 'account_user_id' => access.context.account_user.id, 'original_account_user_id' => @attendance.account_user_id,
      'original_error' => @attendance.error_code, 'checked_at' => Time.current.iso8601(6), 'active_matches' => 0, 'deleted_matches' => 0 }
  end

  def verify_source!(client)
    rights = client.get('getActiveProfile/').fetch('active_profile').fetch('ticket')
    raise Pundit::NotAuthorizedError unless rights.to_s.match?(/\A\d+\z/) && rights.to_i.anybits?(1024)

    [0, 1].each do |deleted|
      parameters = { 'criteria' => [{ 'field' => 1, 'searchtype' => 'contains', 'value' => @attendance.protocol }],
                     'forcedisplay' => [2], 'range' => '0-0', 'is_deleted' => deleted }
      response = client.get('search/Ticket/', parameters)
      raise JrcServiceDesk::Glpi::Error.new('resolution_recovery_remote_unverified', 409) unless empty_result?(response)
    end
  end

  def empty_result?(response)
    response.is_a?(Hash) && [0, '0'].include?(response['totalcount']) && [nil, [], {}].include?(response['data'])
  end
end
