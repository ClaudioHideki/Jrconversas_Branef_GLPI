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
    Digest::SHA256.hexdigest([ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'], secret_digest].to_json)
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
    return unless attendance

    conversation = attendance.conversation
    conversation.with_lock do
      attendance.reload
      wait = attendance.resolution['ura_wait']
      return unless attendance.closed_at.nil? && eligible?(conversation, attendance, wait) &&
                    conversation.custom_attributes[ATTRIBUTE] == challenge && wait['revision'] == conversation.jrc_effect_control_revision

      origin = wait.fetch('origin')
      token = AccessToken.find_by(id: origin['service_token_id'], owner_type: 'User')
      return unless token && Digest::SHA256.hexdigest(token.token) == origin['service_token_fingerprint']

      JrcFlowEffects::Authority.new(account: conversation.account, user: token.owner, access_token: token).authorize!
      return unless valid_binding?(conversation, origin, origin['organization_id'])

      attendance.protocol
    end
  rescue ActiveRecord::RecordNotFound, Pundit::NotAuthorizedError
    nil
  end

  def self.bind!(conversation, authority, input, challenge)
    time = issued_at(challenge)
    attendance = conversation.branef_attendances.open.first
    wait = attendance&.resolution&.fetch('ura_wait', nil)
    raise Pundit::NotAuthorizedError unless time && attendance && eligible?(conversation, attendance, wait)
    # The HTTP challenge may precede the persisted mirror. A challenge that
    # spans closure of a previous attendance may never bind to its successor.
    raise Pundit::NotAuthorizedError if conversation.branef_attendances.where(closed_at: time..).exists?

    origin = wait.fetch('origin')
    before = JrcFlowEffects::Request.integer(input.fetch('expected_control_revision'), zero: true)
    valid = attendance.protocol_challenge_digest.nil? && authority.credential_identity.all? { |key, value| origin[key] == value } &&
            valid_binding?(conversation, origin, input.fetch('organization_id')) && conversation.jrc_effect_control_revision == before + 1
    # Only the one native reopening transition can precede this controlled attribute write.
    entered_pending = conversation.pending? && origin['conversation_status'] == 'open'
    valid &&= before == wait.fetch('revision') + (entered_pending ? 1 : 0) && (entered_pending || origin['conversation_status'] == conversation.status)
    raise Pundit::NotAuthorizedError unless valid

    wait = wait.merge('revision' => conversation.jrc_effect_control_revision, 'origin' => origin.merge('conversation_status' => conversation.status))
    attendance.update!(protocol_challenge_digest: Digest::SHA256.hexdigest(challenge), resolution: attendance.resolution.merge('ura_wait' => wait))
  end

  def self.eligible?(conversation, attendance, wait)
    wait && wait['state'] == 'entry' && (conversation.pending? || conversation.open?) && !conversation.team_id && !conversation.assignee_id &&
      conversation.assignee_agent_bot_id == wait.dig('origin', 'assignee_agent_bot_id') &&
      JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation) == wait['configuration_id'] &&
      JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation) &&
      wait['menu_sha256'] == ENV['BRANEF_URA_MENU_SHA256'] && conversation.messages.incoming.maximum(:id) == attendance.first_message_id
  end

  def self.valid_binding?(conversation, origin, organization_id)
    origin['organization_id'] == organization_id && JrcBrokerIntegration.exists?(account_id: conversation.account_id, organization_id: organization_id) &&
      JrcBrokerInboxBinding.exists?(account_id: conversation.account_id, inbox_id: conversation.inbox_id, integration_id: origin['integration_id']) &&
      JrcFlowEffects::ControlRevision.snapshot(conversation).fetch('routing_source_hash') == origin['routing_source_hash']
  end
end
