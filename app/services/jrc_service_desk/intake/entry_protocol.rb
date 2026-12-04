# frozen_string_literal: true

# A signed Flow attribute effect binds one lookup to the first authenticated
# incoming mirror. The Flow retains ownership of the public WhatsApp message.
class JrcServiceDesk::Intake::EntryProtocol
  ATTRIBUTE = 'branef_ura_protocol_challenge'
  PREFIX = 'branef-protocol-v1.'

  def self.secret_digest
    ENV['BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256'].to_s
  end

  def self.authenticated?(bearer)
    digest = secret_digest
    digest.match?(/\A[0-9a-f]{64}\z/) && bearer.present? &&
      ActiveSupport::SecurityUtils.secure_compare(digest, Digest::SHA256.hexdigest(bearer))
  end

  def self.purpose
    Digest::SHA256.hexdigest([ENV.fetch('BRANEF_URA_PROTOCOL_SCOPE', nil), secret_digest].to_json)
  end

  def self.issue
    PREFIX + Rails.application.message_verifier(:branef_entry_protocol).generate(
      { 'nonce' => SecureRandom.hex(16), 'at' => Time.current.iso8601(6) }, expires_in: 3.minutes, purpose: purpose
    )
  end

  def self.issued_at(challenge)
    return unless challenge.is_a?(String) && challenge.bytesize.between?(32, 2048) && challenge.start_with?(PREFIX)

    payload = Rails.application.message_verifier(:branef_entry_protocol).verified(challenge.delete_prefix(PREFIX), purpose: purpose)
    Time.iso8601(payload.fetch('at')) if payload
  end

  def self.lookup(challenge)
    return unless issued_at(challenge)

    attendance = JrcServiceDesk::BranefAttendance.open.find_by(protocol_challenge_digest: Digest::SHA256.hexdigest(challenge))
    new(attendance).lookup(challenge) if attendance
  rescue ActiveRecord::RecordNotFound, Pundit::NotAuthorizedError
    nil
  end

  def self.bind!(conversation, authority, input, challenge)
    time = issued_at(challenge)
    attendance = conversation.branef_attendances.open.first
    raise Pundit::NotAuthorizedError unless time && attendance

    # A challenge may precede its mirror but may never cross a previous closure.
    raise Pundit::NotAuthorizedError if conversation.branef_attendances.exists?(closed_at: time..)

    new(attendance, conversation).bind!(authority, input, challenge)
  end

  def initialize(attendance, conversation = attendance.conversation)
    @attendance = attendance
    @conversation = conversation
  end

  def lookup(challenge)
    @conversation.with_lock do
      @attendance.reload
      next unless eligible? && @conversation.custom_attributes[ATTRIBUTE] == challenge
      next unless wait.fetch('revision') == @conversation.jrc_effect_control_revision
      next unless current_actor? && valid_binding?(origin.fetch('organization_id'))

      @attendance.protocol
    end
  end

  def bind!(authority, input, challenge)
    raise Pundit::NotAuthorizedError unless eligible? && @attendance.protocol_challenge_digest.nil?
    raise Pundit::NotAuthorizedError unless authority.credential_identity.all? { |key, value| origin[key] == value }
    raise Pundit::NotAuthorizedError unless valid_binding?(input.fetch('organization_id')) && expected_attribute_change?(input)

    @attendance.update!(protocol_challenge_digest: Digest::SHA256.hexdigest(challenge), resolution: bound_resolution)
  end

  private

  def wait = @attendance.resolution[JrcServiceDesk::Intake::EntryProtocolOrigin::KEY]
  def origin = wait.fetch('origin')

  def eligible?
    return false unless @attendance.closed_at.nil? && wait && JrcServiceDesk::Intake::EntryProtocolOrigin.selected?(@conversation)

    unattended? && @conversation.contact_id == origin['contact_id'] && @conversation.contact_inbox_id == origin['contact_inbox_id'] &&
      @conversation.messages.incoming.maximum(:id) == @attendance.first_message_id
  end

  def bound_resolution
    revision = @conversation.jrc_effect_control_revision
    advanced = wait.merge('revision' => revision, 'origin' => origin.merge('conversation_status' => @conversation.status))
    resolution = @attendance.resolution.merge(JrcServiceDesk::Intake::EntryProtocolOrigin::KEY => advanced)
    timer = resolution['ura_wait']
    return resolution unless timer && timer['state'] == 'entry' && timer['revision'] == wait['revision']
    return resolution unless timer.fetch('origin').slice('service_token_id', 'service_token_fingerprint') ==
                             origin.slice('service_token_id', 'service_token_fingerprint')

    timer_origin = timer.fetch('origin').merge('conversation_status' => @conversation.status)
    resolution.merge('ura_wait' => timer.merge('revision' => revision, 'origin' => timer_origin))
  end

  def unattended?
    (@conversation.pending? || @conversation.open?) && !@conversation.assignee_id && !@conversation.team_id &&
      @conversation.assignee_agent_bot_id == origin['assignee_agent_bot_id']
  end

  def current_actor?
    token = AccessToken.find_by(id: origin.fetch('service_token_id'), owner_type: 'User')
    return false unless token && Digest::SHA256.hexdigest(token.token) == origin.fetch('service_token_fingerprint')

    JrcFlowEffects::Authority.new(account: @conversation.account, user: token.owner, access_token: token).authorize!
    true
  end

  def expected_attribute_change?(input)
    before = JrcFlowEffects::Request.integer(input.fetch('expected_control_revision'), zero: true)
    return false unless @conversation.jrc_effect_control_revision == before + 1

    return before == wait.fetch('revision') if origin['conversation_status'] == @conversation.status

    entered_bot_cycle = origin['conversation_status'] == 'resolved' || (@conversation.pending? && origin['conversation_status'] == 'open')
    entered_bot_cycle && before == wait.fetch('revision') + 1
  end

  def valid_binding?(organization_id)
    binding = { account_id: @conversation.account_id, inbox_id: @conversation.inbox_id, integration_id: origin['integration_id'] }
    origin['organization_id'] == organization_id &&
      JrcBrokerIntegration.exists?(account_id: @conversation.account_id, organization_id: organization_id) &&
      JrcBrokerInboxBinding.exists?(binding) &&
      JrcFlowEffects::ControlRevision.snapshot(@conversation).fetch('routing_source_hash') == origin['routing_source_hash']
  end
end
