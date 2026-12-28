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

    prior if next_cycle?(cycles, prior)
  end

  def self.next_cycle?(cycles, prior)
    first = prior.resolution[KEY]
    first && prior.last_message_id && first > prior.last_message_id && cycles.where('id > ?', prior.id).exists?(first_message_id: first)
  end

  def self.matches?(demand, attendance, wait)
    return false unless demand && wait && wait['state'] == 'admitted'
    return false if attendance.account_user_id || attendance.resolution['human_handoff']

    same_episode?(demand, wait) && same_protocol?(demand, attendance)
  end

  def self.same_protocol?(demand, attendance)
    source = demand.source_context
    source['ura_inactivity'] == true && source['attendance_id'] == attendance.id && source['branef_protocol'] == attendance.protocol
  end

  def self.same_episode?(demand, wait)
    wait['demand_id'] == demand.id && demand.source_context['last_incoming_id'] == wait['last_incoming_id'] &&
      demand.episode_key == wait['episode_key'] && demand.account_user_id == wait['member_id']
  end
  private_class_method :matches?, :same_episode?, :same_protocol?, :next_cycle?
end
