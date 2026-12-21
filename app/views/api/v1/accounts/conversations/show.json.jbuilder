json.partial! 'api/v1/conversations/partials/conversation', formats: [:json], conversation: @conversation
json.contact_inbox @conversation.contact_inbox&.as_json(only: [:id, :contact_id, :inbox_id, :source_id])
if Current.user.is_a?(User) && Current.account_user
  references = JrcServiceDesk::Glpi::LinkedReferences.new.call(
    user_context: { account: Current.account, user: Current.user, account_user: Current.account_user }, conversation_id: @conversation.id)
  json.glpi_references references
  if JrcServiceDesk::BranefAttendance.enabled?(@conversation)
    history = @conversation.branef_attendances.order(id: :desc).select(:id, :conversation_id, :first_message_id, :closed_at, :remote_id)
    visible = references.fetch(:items).filter_map do |item|
      reference = item.fetch(:reference)
      reference['remote_id'] if reference['itemtype'] == 'Ticket'
    end
    visible |= JrcServiceDesk::Glpi::SharedTicketNumbers.for_conversation(
      @conversation, account: Current.account, user: Current.user, account_user: Current.account_user
    )
    attendance = @conversation.branef_attendances.order(id: :desc).first
    json.branef_resolution do
      json.enabled true
      json.history history do |entry|
        json.protocol "JRC-#{@conversation.display_id}-#{entry.first_message_id}"
        json.closed entry.closed_at.present?
        json.ticket entry.remote_id if entry.remote_id && visible.include?(entry.remote_id)
      end
      json.protocol attendance&.protocol
      json.state attendance&.state
      json.menu_reentry JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation, attendance)
      if attendance&.resolution&.key?('n3_group_id') && attendance.state == 'confirmed'
        json.escalated true
        json.n3_waiting !attendance.resolution.key?('n3_return')
        json.remote_id attendance.remote_id
      end
    end
  end
end
