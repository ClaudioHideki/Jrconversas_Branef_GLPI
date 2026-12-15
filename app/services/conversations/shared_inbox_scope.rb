# An additive list scope. The underlying conversation permissions remain authoritative.
class Conversations::SharedInboxScope
  def initialize(conversations:, account:, user:, include_participating: false)
    @conversations = conversations
    @account = account
    @user = user
    @include_participating = include_participating
  end

  def metadata
    @metadata ||= begin
      ids = member_inbox_ids - Conversations::InboxVisibility.new(account: @account, user: @user).exclusive_inbox_ids
      enabled = allowed? && ids.any?
      configured = support_inboxes(ids)
      shared = enabled ? Conversations::SharedInboxRouting.new(account: @account, user: @user, inbox_ids: ids - configured).perform : []
      # The remote snapshot must not retain access revoked while HTTP was in flight.
      ApplicationRecord.uncached do
        enabled &&= allowed?
        result = { enabled: enabled, inbox_ids: enabled ? ((shared | configured) & member_inbox_ids).sort : [] }
        bots = result[:inbox_ids] & support_inboxes(member_inbox_ids)
        result[:bot_inbox_ids] = bots if bots.any?
        supervised = Conversations::InboxVisibility.new(account: @account, user: @user).supervised_inbox_ids
        result[:supervised_inbox_ids] = supervised if supervised.any?
        result
      end
    end
  end

  def perform
    scope = metadata
    permitted, shared_ids = ApplicationRecord.uncached do
      [Conversations::PermissionFilterService.new(@conversations, @user, @account).perform, allowed? ? scope[:inbox_ids] : []]
    end
    mine = permitted.assigned_to(@user)
    if @include_participating
      participants = ConversationParticipant.where(account_id: @account.id, user_id: @user.id).select(:conversation_id)
      mine = mine.or(permitted.where(id: participants))
    end
    bots = shared_ids & Array(scope[:bot_inbox_ids])
    mine.or(permitted.where(inbox_id: shared_ids, assignee_agent_bot_id: nil)).or(permitted.where(inbox_id: bots))
  end

  private

  def support_inboxes(ids)
    return [] if ENV['BRANEF_JRC_SUPPORT_TEAM_IDS'].blank? || !JrcServiceDesk::BranefAttendance.enabled_for_account?(@account.id)

    ids & JrcServiceDesk::BranefAttendance.inbox_ids.map(&:to_i)
  end

  def allowed?
    member = @account.account_users.find_by(user_id: @user.id)
    return false unless member && %w[agent administrator].include?(member.role)
    return true if member.custom_role_id.nil?

    member.permissions.include?('conversation_manage')
  end

  def member_inbox_ids
    InboxMember.where(user_id: @user.id, inbox_id: @account.inboxes.select(:id)).pluck(:inbox_id)
  end
end
