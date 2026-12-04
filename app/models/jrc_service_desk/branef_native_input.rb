# frozen_string_literal: true

class JrcServiceDesk::BranefNativeInput < ApplicationRecord
  self.table_name = 'jrc_sd_branef_native_inputs'
  self.primary_key = :message_id

  def self.route_digest(conversation)
    route = conversation.contact_inbox
    number_id = conversation.inbox.channel.provider_config['phone_number_id']
    Digest::SHA256.hexdigest([number_id, route.id, route.source_id].to_json)
  end

  def self.record?(message, channel_id)
    digest = Digest::SHA256.hexdigest(message.source_id)
    receipt = create_or_find_by!(channel_id: channel_id, source_digest: digest) do |row|
      row.message_id = message.id
      row.provider_time = message.branef_provider_time
      row.route_digest = message.branef_route_digest
    end
    receipt.message_id == message.id
  end
end
