# frozen_string_literal: true

# The customer can start another menu while GLPI is still finishing a
# previously admitted bot ticket. Only the authenticated mirror may split it.
class JrcServiceDesk::Intake::UraCycleBoundary
  KEY = 'next_menu_input_id'

  def self.split(attendance, message, wait)
    demand = JrcServiceDesk::IntakeDemand.find_by(id: wait['demand_id'], conversation: message.conversation)
    return unless matches?(demand, attendance, wait)

    attendance.update!(closed_at: Time.current, state: 'closed', resolution: attendance.resolution.merge(KEY => message.id))
    JrcServiceDesk::BranefAttendance.create!(conversation_id: message.conversation_id, first_message_id: message.id)
  end

  def self.finish(demand, attendance)
    return demand.conversation.resolved! unless attendance
    return attendance.save! if attendance.resolution.key?(KEY)

    demand.conversation.resolve_branef_attendance!(attendance)
  end

  def self.sealed(demand)
    source = demand.source_context
    return unless source['attendance_id'] && !source['native_run_id']

    cycles = demand.conversation.branef_attendances
    prior = cycles.find_by(id: source['attendance_id'], state: 'closed')
    return unless prior&.closed_at && matches?(demand, prior, prior.resolution['ura_wait'])

    first = prior.resolution[KEY]
    return unless first && prior.last_message_id && first > prior.last_message_id && cycles.where('id > ?', prior.id).exists?(first_message_id: first)

    prior
  end

  def self.matches?(demand, attendance, wait)
    return false unless demand && wait && wait['state'] == 'admitted' && wait['demand_id'] == demand.id

    source = demand.source_context
    source['ura_inactivity'] == true && source['attendance_id'] == attendance.id && source['branef_protocol'] == attendance.protocol &&
      source['last_incoming_id'] == wait['last_incoming_id'] && demand.episode_key == wait['episode_key'] &&
      demand.account_user_id == wait['member_id'] && attendance.account_user_id.nil? && !attendance.resolution['human_handoff']
  end
  private_class_method :matches?
end
