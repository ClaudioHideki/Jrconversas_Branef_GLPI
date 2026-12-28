# frozen_string_literal: true

# An N3 ticket belongs to the group, not the initiating technician. Only the
# delivery and solution jobs may verify their own group-only creation.
class JrcServiceDesk::BranefResolution::EscalationReceipt < ActiveSupport::CurrentAttributes
  attribute :attendance

  def self.allowed?(access, client, ticket)
    attendance && instance.matches?(access, client, ticket)
  end

  def matches?(access, client, ticket)
    member = access.context.account_user
    return false unless attendance.conversation.account_id == access.context.account.id && attendance.account_user_id == member.id
    return false unless %w[queued confirmed].include?(attendance.state) && attendance.remote_id.present?

    selection = attendance.resolution
    group = ENV['BRANEF_GLPI_N3_GROUP_ID']
    return false unless group.to_i.positive? && selection['n3_group_id'].to_s == group && selection['intent'] == 'plan' &&
                        selection['opening_status'] == 1 && selection['connection_id'] == access.connection.id &&
                        selection['connection_version'] == access.connection.lock_version
    return false unless access.connection.primary_source? && access.context.capability?(:conversations_link) &&
                        access.context.capability?(:tickets_create) && JrcServiceDesk::BranefAttendance.enabled?(attendance.conversation) &&
                        ConversationPolicy.new(access.context.to_h, attendance.conversation).show?
    return false unless ticket['id'].to_s == attendance.remote_id.to_s && ticket['is_deleted'].to_i.zero? &&
                        ticket['name'].to_s.start_with?("[#{attendance.protocol}] ")

    entity = JrcServiceDesk::Glpi::Identifiers.remote(ticket.fetch('entities_id'))
    return false unless JrcServiceDesk::BranefResolution::Permission.entity_allowed?(access, entity)

    receipt = JrcServiceDesk::GlpiCommand.find_by(account_id: attendance.conversation.account_id, glpi_connection: access.connection,
      connection_version: access.connection.lock_version, account_user: member, entity_id: entity, remote_id: attendance.remote_id,
      state: 'succeeded', operation: 'ticket.create', idempotency_key: "branef-resolution/#{attendance.protocol}/plan/create")
    return false unless receipt&.template_policy&.fetch('branef_new', false) && receipt.request_payload['_groups_id_assign'].to_s == group

    assigned = client.collection("Ticket/#{attendance.remote_id}/Group_Ticket/").any? do |row|
      row['tickets_id'].to_s == attendance.remote_id.to_s && row['type'].to_s == '2' && row['groups_id'].to_s == group
    end
    assigned || pending_assignment?(receipt, ticket, group)
  end

  private

  def pending_assignment?(receipt, ticket, group)
    attendance.state == 'queued' && receipt.result['pending_n3_group_id'].to_s == group &&
      receipt.updated_at >= 2.minutes.ago && %w[1 2].include?(ticket['status'].to_s) &&
      receipt.technical_user_id.present? && ticket['users_id_lastupdater'].to_s == receipt.technical_user_id.to_s &&
      ticket['date_mod'].present? && ticket['date_mod'] == receipt.result['date_mod']
  end
end
