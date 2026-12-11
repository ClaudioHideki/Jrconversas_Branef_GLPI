# frozen_string_literal: true

# Explicit review of one expired, unarmed episode affected by internal NICO guidance.
# This schedules the existing owner; it never creates a message or calls GLPI.
class JrcServiceDesk::Intake::UraMenuRecovery
  def initialize(attendance, protocol:, menu_id:, control_revision:, previous_menu_sha256: nil)
    @attendance = attendance
    @conversation = attendance.conversation
    @protocol = protocol
    @menu_id = menu_id
    @reviewed_revision = control_revision
    @previous_menu_sha256 = previous_menu_sha256
  end

  def call!
    @conversation.with_lock('FOR NO KEY UPDATE') do
      @attendance.reload
      @wait = @attendance.resolution['ura_wait']
      verify_scope!
      next @attendance if replay?

      authorize_origin!
      verify_episode!
      arm!
      @attendance
    end
  end

  private

  def verify_scope!
    selected = JrcServiceDesk::Intake::UraMenuClock.configuration_id(@conversation)
    valid = @protocol == @attendance.protocol && @wait && selected == @wait['configuration_id']
    raise ArgumentError, 'menu_recovery_scope_changed' unless valid && selected

    @config = JrcServiceDesk::IntakeConfiguration.find_by(id: selected, account_id: @conversation.account_id, inbox_id: @conversation.inbox_id)
    valid = @config && JrcServiceDesk::Intake::UraInactivity.enabled?(@config, @conversation)
    raise ArgumentError, 'menu_recovery_configuration_changed' unless valid
  end

  def replay?
    %w[armed admitted].include?(@wait['state']) && @wait.dig('reviewed_menu', 'menu_id') == @menu_id && @wait['menu_id'] == @menu_id
  end

  def authorize_origin!
    @member = @conversation.account.account_users.find(@wait.fetch('member_id'))
    token = AccessToken.find_by!(id: @wait.fetch('origin').fetch('service_token_id'), owner_type: 'User', owner_id: @member.user_id)
    authority = JrcFlowEffects::Authority.new(account: @conversation.account, user: @member.user, access_token: token).authorize!
    context = JrcServiceDesk::OperationalContext.new(account: @conversation.account, user: @member.user, account_user: @member)
    origin = JrcServiceDesk::Intake::Origin.capture(authority: authority, context: context, conversation: @conversation, configuration: @config)
    valid = context.native_operator? && context.capability?(:tickets_create) && origin == @wait.fetch('origin')
    raise Pundit::NotAuthorizedError unless valid
  end

  def verify_episode!
    @first = @conversation.messages.find(@attendance.first_message_id)
    @mirrors = @conversation.messages.where('id > ?', @first.id).reorder(:id).to_a
    @menu = @mirrors.last
    raise ArgumentError, 'menu_recovery_not_eligible' unless eligible? && valid_mirrors? && valid_guidance? && exact_control?
  end

  def eligible?
    waiting = JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(@conversation) && !@conversation.assignee_agent_bot_id
    waiting && fresh_attendance? && uncategorized_route? && no_remote_work?
  end

  def fresh_attendance?
    @attendance.closed_at.nil? && @attendance.state == 'open' && @attendance.remote_id.nil? && @wait['state'] == 'entry' && @wait['deadline'].nil?
  end

  def uncategorized_route?
    route = @config.mappings.fetch('ura_inactivity_test')
    route['allow_uncategorized'] == true && route['category_id'].nil?
  end

  def no_remote_work?
    account = @conversation.account
    episode = @wait.fetch('episode_key')
    JrcFlowEffects::Request::UUID.match?(episode) &&
      !JrcServiceDesk::IntakeDemand.exists?(conversation: @conversation) &&
      !JrcServiceDesk::GlpiReferenceLink.exists?(account: account, conversation: @conversation) &&
      !JrcServiceDesk::GlpiCommand.where(account: account).exists?(['idempotency_key LIKE ?', "intake/#{episode}/%"])
  end

  def valid_mirrors?
    return false unless @mirrors.size == 2 && @menu.id == @menu_id && @mirrors.all? { |message| original_mirror?(message) }

    reviewed_prompt?
  end

  def reviewed_prompt?
    @mirrors.first.content.to_s.include?(@protocol) && @menu.created_at <= 10.minutes.ago && approved_checksum?
  end

  def approved_checksum?
    configured = ENV.fetch('BRANEF_URA_MENU_SHA256')
    return false unless Digest::SHA256.hexdigest(@menu.content.to_s) == configured
    return @wait['menu_sha256'] == configured if @previous_menu_sha256.nil?

    @previous_menu_sha256.is_a?(String) && @previous_menu_sha256.match?(/\A[a-f0-9]{64}\z/) && @wait['menu_sha256'] == @previous_menu_sha256
  end

  def original_mirror?(message)
    message.outgoing? && !message.private? && message.text? && message.inbox_id == @conversation.inbox_id &&
      message.sender_type == 'User' && message.sender_id == @member.user_id && delivered_mirror?(message)
  end

  def delivered_mirror?(message)
    attributes = message.content_attributes
    %w[delivered read].include?(message.status) && attributes.values_at('jrc_broker_historical', 'jrc_broker_message_origin').none? &&
      JrcFlowEffects::Request::UUID.match?(attributes['jrc_broker_message_id'].to_s)
  end

  def valid_guidance?
    attributes = @conversation.custom_attributes
    return false unless attributes.keys == ['nico_assistance']

    guidance = attributes.fetch('nico_assistance')
    return false unless guidance.is_a?(Hash)

    expected = JrcNico::IntentClassifier.call(@first).except('detected_at')
    guidance.except('detected_at') == expected &&
      Time.iso8601(guidance.fetch('detected_at')).between?(@first.created_at.change(usec: 0), @menu.created_at)
  end

  def exact_control?
    current = @conversation.jrc_effect_control_revision
    @first.incoming? && @first.sender == @conversation.contact && @wait.fetch('origin')['conversation_status'] == 'pending' &&
      current == @reviewed_revision && current == @wait.fetch('revision') + @mirrors.size + 1
  end

  def arm!
    review = { 'menu_id' => @menu_id, 'prior_revision' => @wait.fetch('revision'), 'control_revision' => @reviewed_revision,
               'component' => 'nico_guidance', 'reviewed_at' => Time.current.iso8601(6) }
    review['previous_menu_sha256'] = @previous_menu_sha256 if @previous_menu_sha256
    wait = @wait.merge(
      'state' => 'armed', 'revision' => @reviewed_revision, 'menu_id' => @menu_id, 'menu_sha256' => ENV.fetch('BRANEF_URA_MENU_SHA256'),
      'deadline' => (@menu.created_at + 10.minutes).iso8601(6), 'reviewed_menu' => review
    )
    @attendance.update!(resolution: @attendance.resolution.merge('ura_wait' => wait))
  end
end
