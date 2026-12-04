# frozen_string_literal: true

# One clock per new, explicitly selected Branef attendance. Only the authenticated
# live message endpoint can bind the principal and identify the first menu.
class JrcServiceDesk::Intake::UraMenuClock
  WAIT = 'ura_wait'

  def self.configuration_id(conversation)
    account_id, inbox_id, config_id, contact_id, extra = ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'].to_s.split('/', -1)
    return unless extra.nil? && config_id.to_s.match?(/\A[1-9]\d*\z/) && ENV['BRANEF_URA_MENU_SHA256'].to_s.match?(/\A[a-f0-9]{64}\z/)
    return unless [account_id, inbox_id, contact_id] == [conversation.account_id, conversation.inbox_id, conversation.contact_id].map(&:to_s)
    return unless JrcServiceDesk::BranefAttendance.enabled?(conversation)

    config_id
  end

  def self.capture(conversation, user, token)
    config_id = configuration_id(conversation)
    return yield unless config_id && user.is_a?(User) && token&.owner == user

    conversation.with_lock('FOR NO KEY UPDATE') do
      message = yield
      new(conversation, config_id).observe(message, user, token)
      message
    end
  end

  def initialize(conversation, config_id)
    @conversation = conversation
    @config_id = config_id
  end

  def observe(message, user, token)
    return unless live_mirror?(message)
    @conversation.reload
    return if @conversation.team_id || @conversation.assignee_id || @conversation.snoozed?

    @attendance = @conversation.branef_attendances.open.first
    return unless @attendance

    @wait = @attendance.resolution[WAIT]
    if message.incoming? && @attendance.first_message_id == message.id && @wait.nil? && message.sender == @conversation.contact
      capture_entry(user, token)
    elsif @wait && @wait['state'] == 'entry' && message.outgoing? && message.sender == user
      capture_prompt(message, user, token)
    end
  rescue Pundit::NotAuthorizedError, ActiveRecord::RecordNotFound
    # A mirror without an authorized intake principal can still be displayed.
    nil
  end

  def expire(attendance)
    @attendance = attendance
    @wait = attendance.resolution[WAIT]
    return unless @wait && %w[armed category_pending].include?(@wait['state']) && attendance.closed_at.nil?
    return if Time.current < Time.iso8601(@wait.fetch('deadline'))
    return update('cancelled') unless unchanged? && @config_id && @wait['menu_sha256'] == ENV['BRANEF_URA_MENU_SHA256']

    config = JrcServiceDesk::IntakeConfiguration.find_by(id: @config_id, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
    return update('category_pending') unless config && JrcServiceDesk::Intake::UraInactivity.enabled?(config, @conversation) &&
                                             config.mappings.dig('ura_inactivity_test', 'category_id').present?
    return update('configuration_changed') if @wait['state'] == 'armed' && @wait['configuration_id'] != config.id.to_s

    create_demand(config)
  end

  private

  def live_mirror?(message)
    attributes = message.content_attributes
    attributes.is_a?(Hash) && !message.private? && !attributes['jrc_broker_historical'] && !attributes['jrc_broker_message_origin'] &&
      JrcFlowEffects::Request::UUID.match?(attributes['jrc_broker_message_id'].to_s)
  end

  def capture_entry(user, token)
    config = JrcServiceDesk::IntakeConfiguration.find_by(id: @config_id, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
    return unless config && !config.current? && config.enabled? && config.remote_writes_enabled?

    authority = JrcFlowEffects::Authority.new(account: @conversation.account, user: user, access_token: token).authorize!
    member = @conversation.account.account_users.find_by!(user: user)
    context = JrcServiceDesk::OperationalContext.new(account: @conversation.account, user: user, account_user: member)
    return unless context.native_operator? && context.capability?(:tickets_create)

    origin = JrcServiceDesk::Intake::Origin.capture(authority: authority, context: context, conversation: @conversation, configuration: config)
    @wait = { 'episode_key' => SecureRandom.uuid, 'configuration_id' => config.id.to_s, 'member_id' => member.id,
              'origin' => origin, 'revision' => @conversation.jrc_effect_control_revision, 'menu_sha256' => ENV.fetch('BRANEF_URA_MENU_SHA256') }
    update('entry')
  end

  def capture_prompt(message, user, token)
    origin = @wait.fetch('origin')
    return unless origin['service_token_id'] == token.id && @wait['member_id'] == @conversation.account.account_users.find_by(user: user)&.id
    return unless valid_prompt_revision? && @conversation.messages.incoming.maximum(:id) == @attendance.first_message_id
    return unless @wait['menu_sha256'] == ENV['BRANEF_URA_MENU_SHA256'] && @wait['configuration_id'] == @config_id

    @wait = @wait.merge('revision' => @conversation.jrc_effect_control_revision,
                        'origin' => origin.merge('conversation_status' => @conversation.status))
    return update('entry') unless Digest::SHA256.hexdigest(message.content.to_s) == @wait.fetch('menu_sha256')
    return unless @conversation.pending?

    update('armed', 'menu_id' => message.id, 'deadline' => (Time.current + 10.minutes).iso8601(6))
  end

  def valid_prompt_revision?
    origin = @wait.fetch('origin')
    # The SQL trigger advances once for this service user's outgoing mirror.
    # A newly opened or reopened bot cycle may also transition once to pending.
    entered_pending = origin.fetch('conversation_status') != 'pending' && @conversation.pending?
    return false unless entered_pending || origin.fetch('conversation_status') == @conversation.status

    expected = @wait.fetch('revision') + 1 + (entered_pending ? 1 : 0)
    @conversation.jrc_effect_control_revision == expected && @conversation.assignee_agent_bot_id == origin['assignee_agent_bot_id']
  end

  def unchanged?
    JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(@conversation) &&
      @conversation.jrc_effect_control_revision == @wait.fetch('revision') &&
      @conversation.messages.incoming.maximum(:id) == @attendance.first_message_id
  end

  def create_demand(config)
    origin = @wait.fetch('origin').merge('ura_inactivity' => true, 'last_incoming_id' => @attendance.first_message_id,
                                         'control_revision' => @wait.fetch('revision'), 'attendance_id' => @attendance.id,
                                         'branef_protocol' => @attendance.protocol)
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
