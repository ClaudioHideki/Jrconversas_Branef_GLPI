# frozen_string_literal: true

# The ordinary webhook listener can run after the next incoming message.
# Deliver a minimal, retryable status event only while the very same bot cycle is closed.
# The Broker deduplicates on remote conversation, control state and updated_at.
class JrcServiceDesk::BranefBotClosureJob < ApplicationJob
  queue_as :high
  retry_on SafeFetch::FetchError, SafeFetch::HttpError, wait: :polynomially_longer, attempts: 5

  def perform(attendance_id)
    attendance = JrcServiceDesk::BranefAttendance.find_by(id: attendance_id)
    return unless attendance&.closed_at && attendance.state == 'confirmed' && attendance.remote_id.present?

    conversation = attendance.conversation
    return unless current_closure?(conversation, attendance)

    inbox = conversation.inbox
    return unless inbox.channel_type == 'Channel::Api' && inbox.account_id == conversation.account_id

    channel = inbox.channel
    return if channel.webhook_url.blank? || channel.secret.blank?

    payload = { event: 'conversation_status_changed', id: conversation.display_id, account: { id: conversation.account_id },
                inbox_id: inbox.id, status: 'resolved', updated_at: conversation.updated_at.to_f,
                meta: { assignee: nil, assignee_type: nil, team: nil } }
    Webhooks::Trigger.execute(channel.webhook_url, payload, :api_inbox_webhook, secret: channel.secret,
                              delivery_id: attendance.resolution.fetch('ura_wait').fetch('episode_key'), strict: true)
  end

  private

  def current_closure?(conversation, attendance)
    return false unless JrcServiceDesk::BranefAttendance.enabled?(conversation) && conversation.resolved?
    return false if conversation.team_id || conversation.assignee_id || conversation.assignee_agent_bot_id
    return false unless conversation.branef_attendances.maximum(:id) == attendance.id

    attributes = attendance.resolution
    wait = attributes['ura_wait']
    return false unless wait && wait['state'] == 'admitted' && %w[ura_inactivity ura_faq_resolved].include?(attributes['ura_completion_cause'])
    return false unless JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation) == wait['configuration_id']

    control = attributes['closed_control']
    control && control['jrc_effect_control_revision'] == conversation.jrc_effect_control_revision &&
      conversation.messages.incoming.maximum(:id) == attendance.last_message_id
  end
end
