# frozen_string_literal: true

class JrcServiceDesk::UraMenuDeadlineJob < ApplicationJob
  queue_as :default
  discard_on ActiveRecord::RecordNotFound

  def perform(attendance_id)
    attendance = JrcServiceDesk::BranefAttendance.find(attendance_id)
    conversation = attendance.conversation
    conversation.with_lock('FOR NO KEY UPDATE') do
      selected = JrcServiceDesk::Intake::UraMenuClock.configuration_id(conversation)
      JrcServiceDesk::Intake::UraMenuClock.new(conversation, selected).expire(attendance.reload)
    end
  end
end
