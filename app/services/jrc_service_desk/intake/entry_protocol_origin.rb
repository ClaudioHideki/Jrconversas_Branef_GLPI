# frozen_string_literal: true

# Captured at the authenticated API mirror. The subsequent scoped Flow effect
# must present the same service principal before the greeting can use this entry.
class JrcServiceDesk::Intake::EntryProtocolOrigin
  KEY = 'entry_protocol'

  def self.selected?(conversation)
    return false unless JrcServiceDesk::BranefAttendance.enabled?(conversation)

    pair = [conversation.account_id, conversation.inbox_id].join('/')
    scope = ENV.fetch('BRANEF_URA_PROTOCOL_SCOPE', '')
    scope == pair || scope == "#{pair}/#{conversation.contact_id}"
  end

  def self.capture(conversation, user, token)
    return yield unless selected?(conversation) && user.is_a?(User) && token&.owner == user

    conversation.with_lock('FOR NO KEY UPDATE') do
      message = yield
      record(Conversation.find(conversation.id), message, user, token) if live_entry?(message, conversation)
      message
    end
  end

  def self.live_entry?(message, conversation)
    attrs = message.content_attributes
    return false unless message.incoming? && message.sender == conversation.contact
    return false if JrcServiceDesk::Intake::UraMenuClock.survey_or_non_live?(message)

    !attrs['jrc_broker_message_origin'] && JrcFlowEffects::Request::UUID.match?(attrs['jrc_broker_message_id'].to_s)
  end

  def self.record(conversation, message, user, token)
    attendance = conversation.branef_attendances.open.first
    return unless attendance && attendance.first_message_id == message.id && !attendance.resolution.key?(KEY)
    return if unavailable?(conversation)

    authority = JrcFlowEffects::Authority.new(account: conversation.account, user: user, access_token: token).authorize!
    origin = evidence(conversation, authority)
    attendance.update!(resolution: attendance.resolution.merge(KEY => { 'revision' => conversation.jrc_effect_control_revision, 'origin' => origin }))
  rescue ActiveRecord::RecordNotFound, Pundit::NotAuthorizedError
    # A mirror can be displayed even if no authenticated greeting can follow it.
    nil
  end

  def self.unavailable?(conversation)
    conversation.assignee_id || conversation.team_id || conversation.snoozed? || conversation.muted?
  end

  def self.evidence(conversation, authority)
    integration = JrcBrokerIntegration.find_by!(account_id: conversation.account_id)
    binding = JrcBrokerInboxBinding.find_by!(account_id: conversation.account_id, inbox_id: conversation.inbox_id)
    snapshot = JrcFlowEffects::ControlRevision.snapshot(conversation)
    authority.credential_identity.merge(
      'organization_id' => integration.organization_id, 'integration_id' => binding.integration_id,
      'contact_id' => conversation.contact_id, 'contact_inbox_id' => conversation.contact_inbox_id,
      'assignee_agent_bot_id' => conversation.assignee_agent_bot_id, 'conversation_status' => conversation.status,
      'routing_source_hash' => snapshot.fetch('routing_source_hash')
    )
  end
end
