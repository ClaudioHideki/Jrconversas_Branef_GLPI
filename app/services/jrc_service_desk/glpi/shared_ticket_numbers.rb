# frozen_string_literal: true

# A shared support conversation exposes the confirmed protocol/number pair.
# Follow-ups, content and operations still require normal GLPI ticket access.
class JrcServiceDesk::Glpi::SharedTicketNumbers
  def self.for_conversation(conversation, **identity)
    return [] unless JrcServiceDesk::BranefAttendance.enabled?(conversation)
    return [] unless conversation.account_id == identity.fetch(:account).id

    Pundit.authorize(identity, conversation, :show?)
    scope = Conversations::SharedInboxScope.new(conversations: Conversation.where(id: conversation.id),
                                                account: identity.fetch(:account), user: identity.fetch(:user))
    return [] unless Array(scope.metadata[:bot_inbox_ids]).include?(conversation.inbox_id)

    access = JrcServiceDesk::Glpi::Access.new(identity).ready!
    return [] unless access.connection.primary_source?

    linked = JrcServiceDesk::GlpiReferenceLink.where(account_id: conversation.account_id, conversation_id: conversation.id)
    JrcServiceDesk::GlpiReference.where(account_id: conversation.account_id, glpi_connection_id: access.connection.id,
                                       id: linked.select(:glpi_reference_id), itemtype: 'Ticket', entity_id: access.entity_ids,
                                       remote_id: conversation.branef_attendances.where(state: 'confirmed').select(:remote_id))
                                 .pluck(:remote_id)
  rescue Pundit::NotAuthorizedError, JrcServiceDesk::Glpi::Error, ActiveRecord::RecordNotFound
    []
  end
end
