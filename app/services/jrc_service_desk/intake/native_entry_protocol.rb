# frozen_string_literal: true

class JrcServiceDesk::Intake::NativeEntryProtocol
  class << self
    def provider_time(event, channel, verified_channel_id, source_id)
      return unless channel.id == verified_channel_id && channel.provider == 'whatsapp_cloud'
      return unless event[:object] == 'whatsapp_business_account'

      change = event.dig(:entry, 0, :changes, 0)
      return unless change && change[:field] == 'messages' && same_number?(change, channel)

      original_time(change.dig(:value, :messages, 0), source_id)
    end

    def inbox?(inbox)
      scope = selected_ids
      return false unless inbox && scope

      scope.take(2) == [inbox.account_id.to_s, inbox.id.to_s] && inbox.channel_type == 'Channel::Whatsapp' &&
        inbox.channel.provider == 'whatsapp_cloud'
    end

    def selected?(conversation)
      return false unless JrcServiceDesk::BranefAttendance.enabled?(conversation) && inbox?(conversation.inbox)

      contact = ENV.fetch('BRANEF_URA_PROTOCOL_SCOPE').split('/')[2]
      contact.nil? || contact == conversation.contact_id.to_s
    end

    def capture(message)
      return unless live_contact?(message)

      conversation = Conversation.lock('FOR NO KEY UPDATE').find(message.conversation_id)
      return unless JrcServiceDesk::BranefNativeInput.route_digest(conversation) == message.branef_route_digest

      previous = last_closed_for_contact(conversation)
      return unless fresh?(message.branef_provider_time, previous)
      return unless JrcServiceDesk::BranefNativeInput.record?(message, conversation.inbox.channel_id)
      return if conversation.resolved? && !reopen(conversation, previous)

      message.conversation = conversation
      JrcServiceDesk::BranefAttendance.capture!(message)
    end

    def incoming?(conversation, message)
      return false unless message && selected?(conversation)

      first_id = conversation.branef_attendances.open.pick(:first_message_id)
      !!(first_id && first_id <= message.id && inputs_after(conversation, message.id - 1).exists?(id: message.id))
    end

    def inputs_after(conversation, message_id)
      return Message.none unless selected?(conversation)

      receipts = JrcServiceDesk::BranefNativeInput.where(channel_id: conversation.inbox.channel_id,
                                                        route_digest: JrcServiceDesk::BranefNativeInput.route_digest(conversation)).select(:message_id)
      conversation.messages.incoming.where(private: false, account_id: conversation.account_id, inbox_id: conversation.inbox_id,
                                           sender: conversation.contact, id: receipts).where('messages.id > ?', message_id).reorder(:id)
    end

    def admit(conversation, message)
      return unless incoming?(conversation, message) && unattended?(conversation)

      conversation.branef_attendances.open.find_by(first_message_id: message.id)&.protocol
    end

    def current?(conversation, protocol)
      return false unless selected?(conversation) && !conversation.resolved?

      attendance = conversation.branef_attendances.open.first
      return false unless attendance && attendance.protocol == protocol

      inputs_after(conversation, attendance.first_message_id - 1).exists?(id: attendance.first_message_id)
    end

    private

    def live_contact?(message)
      message.branef_provider_time && message.sender == message.conversation.contact && !JrcServiceDesk::Intake::UraMenuClock.survey_or_non_live?(message)
    end

    def original_time(original, source_id)
      return if source_id.to_s.empty? || !original || original[:id] != source_id
      return if original[:type] == 'unsupported' || original[:errors]

      stamp = original[:timestamp].to_s
      Time.at(stamp.to_i).utc if /\A[1-9]\d{0,9}\z/.match?(stamp)
    end

    def selected_ids
      scope = ENV.fetch('BRANEF_URA_PROTOCOL_SCOPE', '').split('/', -1)
      scope if [2, 3].include?(scope.length) && scope.all? { |id| /\A[1-9]\d*\z/.match?(id) }
    end

    def fresh?(time, previous)
      time.between?(24.hours.ago, Time.current) && (!previous || time > previous.closed_at)
    end

    def last_closed_for_contact(conversation)
      scope = conversation.slice(:account_id, :inbox_id, :contact_id)
      JrcServiceDesk::BranefAttendance.joins(:conversation).where(conversations: scope)
                                      .where.not(closed_at: nil).order(closed_at: :desc, id: :desc).first
    end

    def unattended?(conversation)
      (conversation.open? || conversation.pending?) && !conversation.assignee_id && !conversation.team_id && !conversation.assignee_agent_bot_id
    end

    def same_number?(change, channel)
      registered = channel.provider_config['phone_number_id']
      !registered.to_s.empty? && change.dig(:value, :metadata, :phone_number_id) == registered
    end

    def reopen(conversation, previous)
      return false unless previous&.conversation_id == conversation.id && !conversation.assignee_agent_bot_id

      control = previous.resolution['closed_control']
      return false unless control && control == conversation.slice(*JrcServiceDesk::Intake::ResolvedMenuReentry::CONTROL_FIELDS)

      conversation.update!(status: :pending, assignee_id: nil, team_id: nil)
    end
  end
end
