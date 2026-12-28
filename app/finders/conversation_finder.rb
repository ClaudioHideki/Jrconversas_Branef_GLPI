class ConversationFinder
  attr_reader :current_user, :current_account, :params

  DEFAULT_STATUS = 'open'.freeze
  SORT_OPTIONS = {
    'last_activity_at_asc' => %w[sort_on_last_activity_at asc],
    'last_activity_at_desc' => %w[sort_on_last_activity_at desc],
    'created_at_asc' => %w[sort_on_created_at asc],
    'created_at_desc' => %w[sort_on_created_at desc],
    'priority_asc' => %w[sort_on_priority asc],
    'priority_desc' => %w[sort_on_priority desc],
    'waiting_since_asc' => %w[sort_on_waiting_since asc],
    'waiting_since_desc' => %w[sort_on_waiting_since desc],
    'priority_desc_created_at_asc' => %w[sort_on_priority_created_at desc],
    'unread' => %w[sort_on_unread desc],

    # To be removed in v3.5.0
    'latest' => %w[sort_on_last_activity_at desc],
    'sort_on_created_at' => %w[sort_on_created_at asc],
    'sort_on_priority' => %w[sort_on_priority desc],
    'sort_on_waiting_since' => %w[sort_on_waiting_since asc]
  }.with_indifferent_access
  # assumptions
  # inbox_id if not given, take from all conversations, else specific to inbox
  # assignee_type if not given, take 'all'
  # conversation_status if not given, take 'open'

  # response of this class will be of type
  # {conversations: [array of conversations], count: {open: count, resolved: count}}

  # params
  # assignee_type, inbox_id, :status

  def initialize(current_user, params)
    @current_user = current_user
    @current_account = current_user.account
    @is_admin = current_account.account_users.find_by(user_id: current_user.id)&.administrator?
    @params = params
  end

  def perform
    set_up

    mine_count, unassigned_count, all_count = set_count_for_all_conversations
    assigned_count = all_count - unassigned_count
    shared = @assignee_type == 'mine_or_shared' ? shared_inbox_scope : nil
    shared_count = shared&.perform&.count

    filter_by_assignee_type
    rows = conversations
    count = {
      mine_count: mine_count,
      assigned_count: assigned_count,
      unassigned_count: unassigned_count,
      all_count: all_count,
      mine_or_shared_count: shared_count
    }.compact
    if branef_workspace?
      count[:workspace_total] = rows.total_count
      count[:workspace_has_more] = rows.current_page < rows.total_pages
    end

    {
      conversations: rows,
      count: count,
      shared_scope: shared&.metadata
    }.compact
  end

  def perform_meta_only
    set_up

    mine_count, unassigned_count, all_count, = set_count_for_all_conversations
    assigned_count = all_count - unassigned_count
    shared = @assignee_type == 'mine_or_shared' ? shared_inbox_scope : nil

    {
      count: {
        mine_count: mine_count,
        assigned_count: assigned_count,
        unassigned_count: unassigned_count,
        all_count: all_count,
        branef_workspace: branef_account? || nil,
        branef_handling_filter: branef_handling_filter_enabled? || nil,
        mine_or_shared_count: shared&.perform&.count
      }.compact,
      shared_scope: shared&.metadata
    }.compact
  end

  def branef_handling_filter_enabled?
    return false unless branef_account?
    return true if @is_admin

    # The filter narrows the permitted relation. It never grants an additional inbox.
    (@assignee_type == 'mine_or_shared' || branef_workspace?) &&
      current_account.account_users.exists?(user_id: current_user.id)
  end

  private

  def branef_account?
    JrcServiceDesk::BranefAttendance.enabled_for_account?(current_account.id)
  end

  def branef_workspace?
    branef_account? && ActiveModel::Type::Boolean.new.cast(params[:branef_workspace])
  end

  def set_up
    set_inboxes
    set_team
    set_assignee_type

    find_all_conversations
    restrict_branef_workspace if branef_workspace?
    filter_by_status unless params[:q]
    filter_by_team
    filter_by_branef_handling
    filter_by_labels
    filter_by_query
    filter_by_source_id
  end

  def set_inboxes
    @inbox_ids = if params[:inbox_id]
                   @current_user.assigned_inboxes.where(id: params[:inbox_id])
                 else
                   @current_user.assigned_inboxes.pluck(:id)
                 end
  end

  def set_assignee_type
    @assignee_type = params[:assignee_type]
  end

  def restrict_branef_workspace
    @conversations = @conversations.where(inbox_id: Array(params[:workspace_inbox_ids])) if params.key?(:workspace_inbox_ids)
    member = current_account.account_users.find_by(user_id: current_user.id)
    return if member&.administrator? && member.custom_role_id.nil?
    return if (Array(member&.permissions) & %w[conversation_manage jrc_contact_center_supervise jrc_contact_center_configure]).any?
    return if @assignee_type == 'mine_or_shared'

    delegated_inboxes = Conversations::InboxVisibility.new(account: current_account, user: current_user).supervised_inbox_ids
    if delegated_inboxes.present? && %w[all unassigned].include?(@assignee_type)
      @conversations = @conversations.where(inbox_id: delegated_inboxes)
    else
      @assignee_type = 'me'
      @conversations = mine_conversations
    end
  end

  def set_team
    @team = current_account.teams.find(params[:team_id]) if params[:team_id]
  end

  def find_conversation_by_inbox
    @conversations = current_account.conversations

    return unless params[:inbox_id]

    @conversations = @conversations.where(inbox_id: @inbox_ids)
  end

  def find_all_conversations
    find_conversation_by_inbox
    # Apply permission-based filtering
    @conversations = Conversations::PermissionFilterService.new(
      @conversations,
      current_user,
      current_account
    ).perform
    filter_by_conversation_type if params[:conversation_type] && !branef_workspace?
    @conversations
  end

  def filter_by_assignee_type
    case @assignee_type
    when 'me'
      @conversations = mine_conversations
    when 'mine_or_shared'
      @conversations = shared_inbox_scope.perform
    when 'unassigned'
      @conversations = @conversations.unassigned
    when 'assigned'
      @conversations = @conversations.assigned
    end
    @conversations
  end

  def filter_by_conversation_type
    case @params[:conversation_type]
    when 'mention'
      conversation_ids = current_account.mentions.where(user: current_user).pluck(:conversation_id)
      @conversations = @conversations.where(id: conversation_ids)
    when 'participating'
      @conversations = current_user.participating_conversations.where(account_id: current_account.id)
    when 'unattended'
      @conversations = @conversations.unattended
    end
    @conversations
  end

  def filter_by_query
    return unless params[:q]

    allowed_message_types = [Message.message_types[:incoming], Message.message_types[:outgoing]]
    @conversations = conversations.joins(:messages).where('messages.content ILIKE :search', search: "%#{params[:q]}%")
                                  .where(messages: { message_type: allowed_message_types }).includes(:messages)
                                  .where('messages.content ILIKE :search', search: "%#{params[:q]}%")
                                  .where(messages: { message_type: allowed_message_types })
  end

  def filter_by_status
    return if params[:status] == 'all'

    status = params[:status] == 'active' ? %w[open pending] : params[:status] || DEFAULT_STATUS
    @conversations = @conversations.where(status: status)
  end

  def filter_by_branef_handling
    return if params[:handling].blank?

    unless branef_handling_filter_enabled?
      @conversations = @conversations.none
      return
    end

    active = @conversations.where(inbox_id: JrcServiceDesk::BranefAttendance.inbox_ids, status: %i[open pending])
    without_bot = active.where(assignee_agent_bot_id: nil)
    @conversations = case params[:handling]
                     when 'active'
                       active
                     when 'needs_reply'
                       without_bot.open.where(assignee_id: nil).or(without_bot.where.not(assignee_id: nil).where.not(waiting_since: nil))
                     when 'in_service'
                       without_bot.where.not(assignee_id: nil).where(waiting_since: nil)
                     when 'bot'
                       active.where.not(assignee_agent_bot_id: nil).or(without_bot.pending.where(assignee_id: nil))
                     when 'human'
                       without_bot.where.not(assignee_id: nil)
                     when 'waiting'
                       without_bot.open.where(assignee_id: nil)
                     else
                       active.none
                     end
  end

  def filter_by_team
    return unless @team

    @conversations = @conversations.where(team: @team)
  end

  def filter_by_labels
    return unless params[:labels]

    @conversations = @conversations.tagged_with(params[:labels], any: true)
  end

  def filter_by_source_id
    return unless params[:source_id]

    @conversations = @conversations.joins(:contact_inbox)
    @conversations = @conversations.where(contact_inboxes: { source_id: params[:source_id] })
  end

  def set_count_for_all_conversations
    return legacy_count_for_all_conversations if @conversations.limit_value || @conversations.offset_value || @conversations.eager_loading?

    counts = @conversations.unscope(:order).pick(
      Arel.sql("COUNT(*) FILTER (WHERE assignee_id = #{current_user.id})"),
      Arel.sql('COUNT(*) FILTER (WHERE assignee_id IS NULL)'),
      Arel.sql('COUNT(*)')
    )
    counts ||= [0, 0, 0]
    counts[0] = mine_conversations.unscope(:order).count if include_participating?
    counts
  end

  def include_participating?
    ActiveModel::Type::Boolean.new.cast(params[:include_participating])
  end

  def mine_conversations
    assigned = @conversations.assigned_to(current_user)
    return assigned unless include_participating?

    participant_conversation_ids = ConversationParticipant.where(account_id: current_account.id, user_id: current_user.id).select(:conversation_id)
    assigned.or(@conversations.where(id: participant_conversation_ids))
  end

  def shared_inbox_scope
    @shared_inbox_scope ||= Conversations::SharedInboxScope.new(conversations: @conversations, account: current_account,
                                                               user: current_user, include_participating: include_participating?)
  end

  def legacy_count_for_all_conversations
    [
      mine_conversations.count,
      @conversations.unassigned.count,
      @conversations.count
    ]
  end

  def current_page
    params[:page] || 1
  end

  def conversations_base_query
    @conversations.includes(
      :taggings, :inbox, :conversation_participants, { assignee: { avatar_attachment: [:blob] } },
      { contact: { avatar_attachment: [:blob] } }, :team, :contact_inbox
    )
  end

  def conversations
    @conversations = conversations_base_query

    sort_by, sort_order = SORT_OPTIONS[params[:sort_by]] || SORT_OPTIONS['last_activity_at_desc']
    @conversations = @conversations.send(sort_by, sort_order)

    @conversations = @conversations.order(id: sort_order) if branef_workspace?

    if params[:updated_within].present? && !branef_workspace?
      @conversations.where('conversations.updated_at > ?', Time.zone.now - params[:updated_within].to_i.seconds)
    else
      @conversations.page(current_page).per(ENV.fetch('CONVERSATION_RESULTS_PER_PAGE', '25').to_i)
    end
  end
end
ConversationFinder.prepend_mod_with('ConversationFinder')
