# frozen_string_literal: true

class JrcServiceDesk::BranefAttendance < ApplicationRecord
  self.table_name = 'jrc_sd_branef_attendances'

  belongs_to :conversation
  belongs_to :account_user, optional: true
  encrypts :transcript

  after_commit :schedule_resolution, if: -> { saved_change_to_closed_at? && state == 'queued' }

  scope :open, -> { where(closed_at: nil) }

  def self.enabled?(conversation)
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] == conversation.account_id.to_s &&
      ENV.fetch('BRANEF_GLPI_RESOLUTION_INBOX_IDS', '').split(',').map(&:strip).include?(conversation.inbox_id.to_s)
  end

  def self.capture!(message)
    Conversation.where(id: message.conversation_id).lock('FOR NO KEY UPDATE').take!
    open.find_or_create_by!(conversation_id: message.conversation_id) { |record| record.first_message_id = message.id }
  end

  def self.open_protocol(conversation)
    return unless enabled?(conversation)

    conversation.branef_attendances.open.first&.protocol
  end

  def protocol
    "JRC-#{conversation.display_id}-#{first_message_id}"
  end

  private

  def schedule_resolution
    JrcServiceDesk::BranefResolutionJob.perform_later(id)
  end
end
