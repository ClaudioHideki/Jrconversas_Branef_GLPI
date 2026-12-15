# frozen_string_literal: true

# One episode per attendance, with a new deadline for each authenticated prompt.
class JrcServiceDesk::Intake::UraMenuClock
  WAIT = 'ura_wait'

  def self.configuration_id(conversation)
    config_id = JrcServiceDesk::Intake::UraInactivityScope.configuration_id(conversation)
    return unless config_id && ENV['BRANEF_URA_MENU_SHA256'].to_s.match?(/\A[a-f0-9]{64}\z/)
    return unless JrcServiceDesk::BranefAttendance.enabled?(conversation)

    config_id
  end

  def self.preserve_resolved?(message)
    conversation = message.conversation
    return false unless conversation.resolved? && configuration_id(conversation)
    return false unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation)

    survey_or_non_live?(message)
  end

  def self.survey_or_non_live?(message)
    return true if CsatSurveys::ChatReply.captured?(message)

    attributes = message.content_attributes
    return true if message.private? || message.input_csat? || attributes['jrc_broker_historical'] || attributes.key?('submitted_values')

    replies_to_survey?(message)
  end

  def self.replies_to_survey?(message)
    return false if message.in_reply_to.blank? && message.in_reply_to_external_id.blank?

    surveys = message.conversation.messages.where(content_type: :input_csat)
    (message.in_reply_to.present? && surveys.exists?(id: message.in_reply_to)) ||
      (message.in_reply_to_external_id.present? && surveys.exists?(source_id: message.in_reply_to_external_id))
  end

  def self.capture(conversation, user, token)
    config_id = configuration_id(conversation)
    return yield unless config_id

    principal = user.is_a?(User) && token&.owner == user

    conversation.with_lock('FOR NO KEY UPDATE') do
      message = yield
      new(conversation, config_id).observe(message, user, token) if principal
      message.tap { JrcServiceDesk::Intake::UraMenuAudit.record(conversation, message, user, token, principal: principal) }
    end
  end

  def initialize(conversation, config_id)
    @conversation = conversation
    @config_id = config_id
  end

  def observe(message, user, token)
    return unless live_mirror?(message)

    @attendance = @conversation.reload.branef_attendances.open.first
    return unless @attendance

    @wait = @attendance.resolution[WAIT]
    if first_incoming?(message) && eligible_entry?(message)
      capture_entry(user, token)
    elsif subsequent_input?(message, user, token)
      update('cancelled', 'revision' => @conversation.jrc_effect_control_revision, 'last_incoming_id' => message.id)
    elsif awaiting_prompt?(message, user)
      capture_prompt(message, user, token)
    end
  rescue Pundit::NotAuthorizedError, ActiveRecord::RecordNotFound
    # A mirror without an authorized intake principal can still be displayed.
    nil
  end

  def expire(attendance)
    @attendance = attendance
    @wait = attendance.resolution[WAIT]
    return unless due?
    return update('cancelled') unless unchanged? && selected_menu?

    config = configuration
    return update('category_pending') unless classification_ready?(config)
    return update('configuration_changed') if @wait['state'] == 'armed' && @wait['configuration_id'] != config.id.to_s

    create_demand(config)
  end

  private

  def unattended?
    !@conversation.team_id && !@conversation.assignee_id && (@conversation.pending? || @conversation.open?)
  end

  def eligible_entry?(message) = unattended? || resolved_reentry?(message)

  def resolved_reentry?(message)
    return false unless @conversation.resolved? && !@conversation.muted? && !@conversation.assignee_agent_bot_id
    return false unless message.text? && message.content.present?

    JrcServiceDesk::Intake::ResolvedMenuReentry.permitted?(@conversation, @attendance)
  end

  def first_incoming?(message)
    message.incoming? && @attendance.first_message_id == message.id && @wait.nil? && message.sender == @conversation.contact
  end

  def awaiting_prompt?(message, user)
    @wait && %w[entry cancelled armed].include?(@wait['state']) && message.outgoing? && message.sender == user
  end

  def subsequent_input?(message, user, token)
    @wait && %w[armed cancelled].include?(@wait['state']) && @wait['menu_id'] &&
      selected_menu? && original_actor?(user, token) && same_prompt_owner? && @conversation.pending? &&
      message.incoming? && message.sender == @conversation.contact && !self.class.survey_or_non_live?(message) &&
      message.id > last_incoming_id && @conversation.jrc_effect_control_revision == @wait.fetch('revision') + 1
  end

  def due?
    @attendance.closed_at.nil? && @wait && %w[armed category_pending].include?(@wait['state']) &&
      Time.current >= Time.iso8601(@wait.fetch('deadline'))
  end

  def configuration
    JrcServiceDesk::IntakeConfiguration.find_by(id: @config_id, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
  end

  def classification_ready?(config)
    config && JrcServiceDesk::Intake::UraInactivity.enabled?(config, @conversation) &&
      JrcServiceDesk::Intake::UraInactivity.classification_ready?(config)
  end

  def selected_menu?
    @config_id && @wait['menu_sha256'] == ENV['BRANEF_URA_MENU_SHA256']
  end

  def live_mirror?(message)
    attributes = message.content_attributes
    attributes.is_a?(Hash) && !message.private? && !attributes['jrc_broker_historical'] && !attributes['jrc_broker_message_origin'] &&
      JrcFlowEffects::Request::UUID.match?(attributes['jrc_broker_message_id'].to_s)
  end

  def capture_entry(user, token)
    config = configuration
    return unless config && JrcServiceDesk::Intake::UraInactivity.enabled?(config, @conversation)

    authority = JrcFlowEffects::Authority.new(account: @conversation.account, user: user, access_token: token).authorize!
    member = @conversation.account.account_users.find_by!(user: user)
    context = JrcServiceDesk::OperationalContext.new(account: @conversation.account, user: user, account_user: member)
    return unless context.native_operator? && context.capability?(:tickets_create)

    origin = JrcServiceDesk::Intake::Origin.capture(authority: authority, context: context, conversation: @conversation, configuration: config)
    origin = reopen_for_ura(origin) if @conversation.resolved?
    @wait = { 'episode_key' => SecureRandom.uuid, 'configuration_id' => config.id.to_s, 'member_id' => member.id,
              'origin' => origin, 'revision' => @conversation.jrc_effect_control_revision, 'menu_sha256' => ENV.fetch('BRANEF_URA_MENU_SHA256'),
              'last_incoming_id' => @attendance.first_message_id }
    update('entry')
  end

  def reopen_for_ura(origin)
    @conversation.update!(status: :pending, team: nil, assignee: nil)
    @conversation = Conversation.find(@conversation.id)
    origin.merge('conversation_status' => @conversation.status, 'team_id' => @conversation.team_id, 'assignee_id' => @conversation.assignee_id)
  end

  def capture_prompt(message, user, token)
    return unless original_actor?(user, token)

    text = message.content.to_s.strip
    menu = menu_prompt?(text)
    reason = prompt_blocker(menu)
    return record_blocked_menu(message, reason) if menu && reason
    return if reason

    @wait = @wait.merge('revision' => @conversation.jrc_effect_control_revision,
                        'origin' => @wait.fetch('origin').merge('conversation_status' => @conversation.status))
    return admit_faq if faq_closure?(text)
    return update(@wait.fetch('state')) unless menu

    update('armed', 'menu_id' => message.id, 'deadline' => 10.minutes.from_now.iso8601(6))
  end

  def menu_prompt?(text)
    return Digest::SHA256.hexdigest(text) == @wait.fetch('menu_sha256') unless @wait['menu_id']

    JrcServiceDesk::Intake::UraPrompt.followup?(text)
  end

  def faq_closure?(text)
    return false unless @wait['state'] == 'cancelled' && JrcServiceDesk::Intake::UraPrompt::FAQ_CLOSURES.key?(text)

    prompt = @conversation.messages.outgoing.find_by(id: @wait['menu_id'])
    input = @conversation.messages.incoming.find_by(id: last_incoming_id)
    JrcServiceDesk::Intake::UraPrompt.faq_closure?(text, prompt&.content.to_s, input&.content.to_s)
  end

  def admit_faq
    config = configuration
    return update('faq_category_pending') unless classification_ready?(config)

    create_demand(config, disposition: 'faq')
  end

  def original_actor?(user, token)
    @wait.fetch('origin')['service_token_id'] == token.id && @wait['member_id'] == @conversation.account.account_users.find_by(user: user)&.id
  end

  def record_blocked_menu(message, reason)
    check = { 'message_id' => message.id, 'reason' => reason, 'observed_revision' => @conversation.jrc_effect_control_revision,
              'expected_revision' => expected_prompt_revision }
    update(@wait.fetch('state'), 'menu_check' => check)
  end

  def prompt_blocker(menu)
    return 'scope_changed' unless selected_menu? && @wait['configuration_id'] == @config_id
    return 'customer_replied' unless current_input?

    return 'ownership_changed' unless same_prompt_owner?
    return 'status_changed' unless valid_prompt_status?(menu)
    return 'control_revision_changed' unless @conversation.jrc_effect_control_revision == expected_prompt_revision

    nil
  end

  def same_prompt_owner?
    unattended? && @conversation.assignee_agent_bot_id == @wait.fetch('origin')['assignee_agent_bot_id']
  end

  def valid_prompt_status?(menu)
    @conversation.pending? || (!menu && @conversation.status == @wait.fetch('origin').fetch('conversation_status'))
  end

  def last_incoming_id = @wait.fetch('last_incoming_id', @attendance.first_message_id)

  def current_input? = @conversation.messages.incoming.maximum(:id) == last_incoming_id

  def expected_prompt_revision
    # The service user's outgoing insert and an optional transition to pending
    # are the only control changes admitted between authenticated mirrors.
    entered_pending = @wait.fetch('origin').fetch('conversation_status') != 'pending' && @conversation.pending?
    @wait.fetch('revision') + (entered_pending ? 2 : 1)
  end

  def unchanged?
    JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(@conversation) &&
      @conversation.jrc_effect_control_revision == @wait.fetch('revision') &&
      current_input?
  end

  def create_demand(config, disposition: nil)
    JrcServiceDesk::BranefResolution::Transcript.capture_bot!(@conversation)
    origin = @wait.fetch('origin').merge('ura_inactivity' => true, 'last_incoming_id' => last_incoming_id,
                                         'control_revision' => @wait.fetch('revision'), 'attendance_id' => @attendance.id,
                                         'branef_protocol' => @attendance.protocol)
    origin['ura_disposition'] = disposition if disposition
    demand = JrcServiceDesk::IntakeDemand.create!(
      account: @conversation.account, inbox: @conversation.inbox, contact: @conversation.contact, conversation: @conversation,
      account_user_id: @wait.fetch('member_id'), intake_configuration: config, episode_key: @wait.fetch('episode_key'),
      state: 'queued', normalized_input: {}, source_context: origin, fingerprint: JrcServiceDesk::CanonicalJson.digest(@wait)
    )
    update('admitted', 'demand_id' => demand.id)
  end

  def update(state, extra = {})
    @attendance.update!(resolution: @attendance.resolution.merge(WAIT => @wait.merge(extra).merge('state' => state)))
  end
end
