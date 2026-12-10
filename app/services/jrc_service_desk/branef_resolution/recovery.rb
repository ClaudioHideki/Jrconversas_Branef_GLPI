# frozen_string_literal: true

# Recovery applies only before any command existed. Uncertain sends keep their
# original reconciliation path and can never be turned into a fresh creation.
class JrcServiceDesk::BranefResolution::Recovery
  def initialize(attendance, identity)
    @attendance = attendance
    @identity = identity
  end

  def prepare!
    return unless @attendance.state == 'needs_attention' && @attendance.error_code == 'forbidden'

    access = JrcServiceDesk::BranefResolution::Permission.access!(@identity)
    verify_local!(access)
    JrcServiceDesk::Glpi::Client.new(access.connection).session { |client| verify_source!(client) }
    @attendance.assign_attributes(state: 'open', error_code: nil, resolution: @attendance.resolution.merge('recovery' => {
      'account_user_id' => access.context.account_user.id, 'original_account_user_id' => @attendance.account_user_id,
      'original_error' => @attendance.error_code, 'checked_at' => Time.current.iso8601(6), 'active_matches' => 0, 'deleted_matches' => 0
    }))
  end

  private

  def verify_local!(access)
    same_scope = @attendance.conversation.account_id == access.context.account.id && @attendance.closed_at.nil? &&
                 @attendance.resolution['intent'] == 'plan' && @attendance.remote_id.nil?
    key = "branef-resolution/#{@attendance.protocol}/%"
    attempted = JrcServiceDesk::GlpiCommand.where(account_id: access.context.account.id).where('idempotency_key LIKE ?', key).exists?
    scope = { account_id: access.context.account.id, conversation_id: @attendance.conversation_id }
    since = @attendance.conversation.messages.find(@attendance.first_message_id).created_at
    linked = JrcServiceDesk::GlpiReferenceLink.where(scope).where(created_at: since..).exists? ||
             JrcServiceDesk::IntakeDemand.where(scope).where(created_at: since..).exists?
    raise JrcServiceDesk::Glpi::Error.new('resolution_recovery_requires_reconciliation', 409) unless same_scope && !attempted && !linked
  end

  def verify_source!(client)
    rights = client.get('getActiveProfile/').fetch('active_profile').fetch('ticket')
    raise Pundit::NotAuthorizedError unless rights.to_s.match?(/\A\d+\z/) && rights.to_i.anybits?(1024)

    [0, 1].each do |deleted|
      response = client.get('search/Ticket/', 'criteria' => [{ 'field' => 1, 'searchtype' => 'contains', 'value' => @attendance.protocol }],
        'forcedisplay' => [2], 'range' => '0-0', 'is_deleted' => deleted)
      empty = response.is_a?(Hash) && [0, '0'].include?(response['totalcount']) && [nil, [], {}].include?(response['data'])
      raise JrcServiceDesk::Glpi::Error.new('resolution_recovery_remote_unverified', 409) unless empty
    end
  end
end
