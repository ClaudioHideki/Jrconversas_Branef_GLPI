# frozen_string_literal: true

class CsatSurveys::ChatSyncJob < ApplicationJob
  class DeliveryPending < StandardError; end
  queue_as :default
  discard_on ActiveRecord::RecordNotFound
  retry_on DeliveryPending, wait: 10.seconds, attempts: 12

  def perform(response_id)
    response = CsatSurveyResponse.find(response_id)
    invitation = response.message
    return unless CsatSurveys::ChatReply.invitation?(invitation)

    attendance = invitation.conversation.branef_attendances.find(invitation.content_attributes.fetch('branef_attendance_id'))
    raise Pundit::NotAuthorizedError unless attendance.protocol == invitation.content_attributes['branef_protocol'] &&
                                           attendance.conversation.account_id == response.account_id
    raise DeliveryPending unless attendance.state == 'confirmed' && attendance.closed_at && attendance.remote_id

    JrcServiceDesk::BranefResolution::Source.new(attendance).synchronize_survey!(response)
  end
end
