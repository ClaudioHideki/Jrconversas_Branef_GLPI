# frozen_string_literal: true

# Explicit rollout scope. A malformed production selection never falls back to the canary.
class JrcServiceDesk::Intake::UraInactivityScope
  def self.scope_parts
    production = ENV.key?('BRANEF_URA_INACTIVITY_SCOPE')
    key = production ? 'BRANEF_URA_INACTIVITY_SCOPE' : 'BRANEF_URA_INACTIVITY_TEST_SCOPE'
    parts = ENV.fetch(key, '').split('/', -1)
    return unless parts.length == (production ? 3 : 4)

    parts if parts.all? { |part| part.match?(/\A[1-9]\d*\z/) }
  end

  def self.configuration_id(conversation)
    parts = scope_parts
    return unless parts && parts.first(2) == [conversation.account_id, conversation.inbox_id].map(&:to_s)
    return unless parts.length == 3 || parts.last == conversation.contact_id.to_s

    parts.third
  end
end
