# frozen_string_literal: true

# Scoped operational evidence only. Never log message text, secrets or customer identifiers.
class JrcServiceDesk::Intake::UraMenuAudit
  def self.record(conversation, message, user, token, principal:)
    wait = conversation.branef_attendances.open.pick(:resolution)&.dig('ura_wait')
    attributes = message.content_attributes
    Rails.logger.info({
      event: 'branef_ura_menu_clock', conversation_id: conversation.id, message_id: message.id,
      principal: principal, actor_id: user&.id, token_id: token&.id, sender_id: message.sender_id, sender_type: message.sender_type,
      message_type: message.message_type, private: message.private?, historical: !!attributes['jrc_broker_historical'],
      observed: !!attributes['jrc_broker_message_origin'], mirror_uuid: JrcFlowEffects::Request::UUID.match?(attributes['jrc_broker_message_id'].to_s),
      menu_match: Digest::SHA256.hexdigest(message.content.to_s) == ENV['BRANEF_URA_MENU_SHA256'],
      wait_state: wait&.fetch('state'), menu_check: wait&.dig('menu_check', 'reason')
    }.to_json)
  end
end
