# frozen_string_literal: true

# GreenChat queue IDs are external. Only an explicitly enabled local team may
# replace the existing support destination, never an individually named agent.
class JrcServiceDesk::BranefResolution::AdminQueue
  NAMES = {
    %w[sisvisa agente_da_visa bahia] => 'admin sisvisa',
    %w[sivisa_plus agente_da_visa alagoinhas] => 'admin alagoinhas',
    %w[sivisa_plus agente_da_visa itabuna] => 'admin itabuna'
  }.freeze

  def self.for(conversation, profile)
    name = NAMES[profile]
    return unless name

    ids = JrcServiceDesk::BranefAttendance.support_team_ids(conversation)
    team = conversation.account.teams.lock('FOR SHARE').find_by(id: ids, name: name, allow_auto_assign: true)
    return unless team

    eligible = conversation.account.account_users.where(auto_assignment_enabled: true).select(:user_id)
    members = conversation.inbox.inbox_members.where(user_id: eligible).select(:user_id)
    team.id if team.team_members.exists?(user_id: members)
  end
end
