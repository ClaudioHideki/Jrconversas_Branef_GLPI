# frozen_string_literal: true

# A reviewed historical resolution is a hint for the NEXT live input only.
# Never synthesize an attendance, replay an input, or change the original close.
class JrcServiceDesk::Intake::MenuClosureReview
  Reentry = JrcServiceDesk::Intake::ResolvedMenuReentry

  def self.record!(conversation, attendance_id:, revision:, message_id:, reason:)
    conversation.with_lock('FOR NO KEY UPDATE') do
      cycle = conversation.branef_attendances.order(id: :desc).lock.first
      check_snapshot!(conversation, cycle, attendance_id, message_id, revision)
      raise ArgumentError, 'review_reason_required' if reason.blank?
      raise ArgumentError, 'review_not_allowed' unless eligible?(conversation, cycle)

      key = marker(conversation, cycle)
      Audited::Audit.find_by(auditable: conversation, request_uuid: key) ||
        Audited::Audit.create!(auditable: conversation, associated: conversation.account, action: 'update', request_uuid: key,
                               comment: 'Reviewed BRANEF menu reentry',
                               audited_changes: { 'menu_reentry_review' => { 'last_message_id' => message_id,
                                                                             'revision' => revision, 'reason' => reason } })
    end
  end

  def self.available?(conversation, cycle)
    eligible?(conversation, cycle) &&
      Audited::Audit.exists?(auditable: conversation, request_uuid: marker(conversation, cycle))
  end

  def self.check_snapshot!(conversation, cycle, attendance_id, message_id, revision)
    raise ArgumentError, 'review_cycle_changed' unless cycle&.id == attendance_id && !conversation.branef_attendances.open.exists?
    raise ArgumentError, 'review_message_changed' unless message_id.present? && conversation.messages.maximum(:id) == message_id
    raise ArgumentError, 'review_control_changed' unless conversation.jrc_effect_control_revision == revision
  end

  def self.eligible?(conversation, cycle)
    return false unless Reentry.resolved_menu?(conversation)
    return true unless cycle
    return false unless cycle.conversation_id == conversation.id && cycle.closed_at && %w[closed confirmed needs_attention].include?(cycle.state)

    reviewable_ticket?(cycle)
  end

  def self.reviewable_ticket?(cycle)
    !cycle.resolution['n3_group_id'] || cycle.resolution['n3_return'].present? ||
      (cycle.state == 'confirmed' && cycle.remote_id.present? && cycle.resolution['ticket_continues'] == true)
  end

  def self.marker(conversation, cycle)
    identity = [conversation.account_id, conversation.inbox_id, conversation.id, conversation.contact_id,
                conversation.contact_inbox_id, conversation.jrc_effect_control_revision, cycle&.id, cycle&.state,
                cycle&.closed_at&.iso8601(6), cycle&.remote_id]
    "branef-menu-review-#{Digest::SHA256.hexdigest(identity.to_json)}"
  end
  private_class_method :marker, :eligible?, :reviewable_ticket?, :check_snapshot!
end
