# frozen_string_literal: true

module JrcServiceDesk::BranefResolution::ReopenedConversation
  private

  def reopened_preview(attendance)
    return if attendance || !@conversation.open?

    finished = completed_without_new_input
    return unless finished

    { enabled: true, finish_reopened: true, protocol: finished.protocol, remote_id: finished.remote_id, routes: [] }
  end

  # Reopening the inbox card alone does not create a second customer request.
  # Recheck the latest cycle and the message boundary under the conversation
  # lock when submitting. Never fall back to resolving a newly arrived request.
  def completed_without_new_input
    latest = @conversation.branef_attendances.order(id: :desc).first
    return unless latest&.closed_at && latest.state == 'confirmed' && latest.remote_id.present? && latest.last_message_id
    return if latest.resolution['intent'] == 'plan'
    return if latest.resolution['n3_group_id'] && !latest.resolution['n3_return']
    return if new_incoming?(latest)

    latest
  end

  def new_incoming?(latest)
    incoming = @conversation.messages.incoming.where(private: false).where('id > ?', latest.last_message_id)
    incoming.select(:id, :source_id, :content_attributes).any? { |message| !silent_history?(message) }
  end

  def silent_history?(message)
    data = message.content_attributes
    return false unless data['jrc_broker_historical'] == true && data['jrc_history_request_hash'].to_s.match?(/\A[a-f0-9]{64}\z/)

    message.source_id.to_s.match?(/\Ajrc-history:[a-f0-9-]{36}:[a-f0-9-]{36}\z/) &&
      message.source_id.split(':').last == data['jrc_broker_message_id']
  end

  def close_empty_cycle(latest)
    @conversation.finish_reopened_branef!
    return unless JrcServiceDesk::Intake::ResolvedMenuReentry.menu_selected?(@conversation)

    JrcServiceDesk::Intake::ResolvedMenuReentry.capture(@conversation, latest)
    latest.save!
  end

  def finish_reopened(protocol)
    @conversation.with_lock('FOR NO KEY UPDATE') do
      latest = completed_without_new_input
      unless latest && latest.protocol == protocol && (@conversation.open? || @conversation.resolved?) &&
             !@conversation.branef_attendances.open.exists?
        raise JrcServiceDesk::BranefResolution::Invalid, 'conversation_changed'
      end

      close_empty_cycle(latest) unless @conversation.resolved?
      latest
    end
  end
end
