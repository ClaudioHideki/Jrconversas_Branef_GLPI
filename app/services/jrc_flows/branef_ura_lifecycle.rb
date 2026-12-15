# frozen_string_literal: true

class JrcFlows::BranefUraLifecycle
  class << self
    def profile?(settings) = settings['branef_ura_version'] == 1

    def direct?(conversation, settings)
      return false unless settings['inbox_ids'] == [conversation.inbox_id]

      inbox = conversation.inbox
      inbox.whatsapp? && inbox.channel.provider == 'whatsapp_cloud' &&
        !JrcBrokerInboxBinding.exists?(inbox_id: inbox.id) && !JrcFlows::Access.inbox_bot_owned?(conversation)
    end

    def incoming?(conversation, settings, message)
      message && direct?(conversation, settings) && JrcServiceDesk::Intake::NativeEntryProtocol.incoming?(conversation, message)
    end

    def admit(conversation, settings, message)
      return unless incoming?(conversation, settings, message)

      JrcServiceDesk::Intake::NativeEntryProtocol.admit(conversation, message)
    end

    def current?(run)
      direct?(run.conversation, run.settings) && JrcServiceDesk::Intake::NativeEntryProtocol.current?(run.conversation, run.variables['branef_protocol'])
    end

    def first_input?(run) = run.settings['branef_first_input_id'] == run.node_id

    def first_menu_due?(run, version, now)
      first_input?(run) && run.status == 'waiting' && version == run.wake_version && run.wake_at && run.wake_at <= now
    end

    def confirmed_menu?(message, run_id, node_id)
      return false unless message && message.source_id.present? && message.status != 'failed'

      attributes = message.content_attributes
      attributes.values_at('jrc_flow_run_id', 'jrc_flow_node_id', 'jrc_flow_delivery') == [run_id, node_id, 'channel_processed']
    end

    def wait_for_menu(run, menu)
      return unless first_input?(run) && menu&.persisted? && current?(run)
      return unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(run.conversation)

      JrcFlows::BranefMenuDeadline.new(run).arm(menu)
    end

    def menu_delivered(menu)
      conversation = Conversation.find(menu.conversation_id)
      return unless JrcServiceDesk::Intake::NativeEntryProtocol.selected?(conversation)
      return unless JrcServiceDesk::Intake::UraInactivity.selected_contact?(conversation)

      conversation.with_lock do
        run = JrcFlowRun.live.lock.find_by(id: menu.content_attributes['jrc_flow_run_id'], conversation_id: conversation.id)
        return unless run && run.status == 'waiting' && profile?(run.settings) && first_input?(run) && current?(run)
        return unless confirmed_menu?(menu, run.id, run.node_id)

        JrcFlows::BranefMenuDeadline.new(run).confirm_delivery(menu)
      end
    end

    def expire_first_menu(run)
      JrcFlows::BranefMenuDeadline.new(run).expire
      # The same customer can still answer this menu after the review point.
      run.update!(wake_at: nil, wake_version: run.wake_version + 1)
    end

    def handoff!(run)
      conversation = run.conversation
      raise Pundit::NotAuthorizedError unless current?(run)

      JrcServiceDesk::BranefResolution::Transcript.handoff!(conversation)
      config = JrcServiceDesk::IntakeConfiguration.lock('FOR SHARE').find_by(account_id: run.account_id, inbox_id: conversation.inbox_id,
                                                                            current: true, enabled: true)
      return unless config

      input = %w[system profile location reason subject severity impact urgency email].index_with { |key| run.variables["branef_#{key}"].presence }
      JrcServiceDesk::BranefResolution::HandoffContext.new(conversation, config, input).capture
    end
  end
end
