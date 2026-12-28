# frozen_string_literal: true

class JrcServiceDesk::BranefAttendance < ApplicationRecord
  self.table_name = 'jrc_sd_branef_attendances'

  belongs_to :conversation
  belongs_to :account_user, optional: true
  encrypts :transcript

  after_commit :publish_protocol, if: -> { self.class.enabled?(conversation) && protocol_changed? }

  after_commit :schedule_resolution, if: -> { state == 'queued' && (saved_change_to_closed_at? || saved_change_to_state?) }

  after_commit :schedule_menu_deadline, if: :new_menu_deadline?
  after_update_commit :notify_bot_closure, if: -> { saved_change_to_closed_at? && closed_at && state == 'confirmed' }

  scope :open, -> { where(closed_at: nil) }

  def self.enabled?(conversation)
    enabled_for_account?(conversation.account_id) && inbox_ids.include?(conversation.inbox_id.to_s)
  end

  def self.enabled_for_account?(account_id)
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] == account_id.to_s && inbox_ids.present?
  end

  def self.inbox_ids
    ENV.fetch('BRANEF_GLPI_RESOLUTION_INBOX_IDS', '').split(',').map(&:strip).reject(&:blank?)
  end

  def self.support_team_ids(conversation)
    return [] unless enabled?(conversation)

    ENV.fetch('BRANEF_JRC_SUPPORT_TEAM_IDS', '').split(',').map(&:strip).grep(/\A[1-9]\d*\z/).map(&:to_i).uniq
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

  def protocol_link_state
    return 'unconfirmed' if error_code == 'write_not_confirmed' || state == 'needs_attention'
    return 'pending' if state == 'queued'
    return 'no_link' if remote_id.nil? && closed_at && state == 'closed'

    nil
  end

  def self.survey_messages(conversation)
    messages = conversation.messages.where(content_type: :input_csat)
    return messages unless enabled?(conversation)

    attendance = conversation.branef_attendances.order(:id).last
    attendance ? messages.where('id > ?', attendance.first_message_id) : messages
  end

  def self.survey_attributes(conversation)
    return {} unless enabled?(conversation)

    attendance = conversation.branef_attendances.order(:id).last
    attendance ? { branef_protocol: attendance.protocol, branef_attendance_id: attendance.id } : {}
  end
  private

  def protocol_changed?
    saved_change_to_id? || saved_change_to_state? ||
      (saved_change_to_resolution? && resolution_before_last_save&.dig('n3_return') != resolution['n3_return'])
  end

  def publish_protocol
    conversation.dispatch_conversation_updated_event
  end

  def new_menu_deadline?
    wait = resolution['ura_wait']
    previous = resolution_before_last_save&.dig('ura_wait')
    closed_at.nil? && saved_change_to_resolution? && wait&.fetch('state') == 'armed' &&
      wait.slice('state', 'menu_id', 'deadline') != previous&.slice('state', 'menu_id', 'deadline')
  end

  def notify_bot_closure
    return unless resolution['ura_completion_cause'] && resolution.dig('ura_wait', 'state') == 'admitted'

    JrcServiceDesk::BranefBotClosureJob.perform_later(id)
  end

  def schedule_menu_deadline
    deadline = Time.iso8601(resolution.fetch('ura_wait').fetch('deadline'))
    JrcServiceDesk::UraMenuDeadlineJob.set(wait_until: deadline).perform_later(id)
  end

  def schedule_resolution
    JrcServiceDesk::BranefResolutionJob.perform_later(id)
  end
end
