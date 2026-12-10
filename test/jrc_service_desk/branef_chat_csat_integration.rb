# frozen_string_literal: true

require_relative 'branef_resolution_integration'

class BranefChatCsatIntegrationTest < BranefResolutionIntegrationTest
  def setup
    super
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
  end

  def teardown
    ENV.delete('BRANEF_CSAT_CHAT_SCOPE')
    super
  end

  def test_customer_rates_in_chat_without_a_new_attendance_and_native_csat_keeps_the_protocol
    incoming('Synthetic attended request')
    @conversation.update!(status: :open, assignee: @user)
    attendance = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'resolve'
    )
    invitation = write_message(:template, nil, 'Como você classifica esse atendimento?', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
                            .merge(CsatSurveys::ChatReply.invitation_attributes(@conversation)))
    assert_includes invitation.webhook_content, '5 - Excelente'
    refute_includes invitation.webhook_content, '/survey/responses/'
    reply = incoming('5')
    assert CsatSurveys::ChatReply.captured?(reply)
    assert @conversation.reload.resolved?
    assert_empty @conversation.branef_attendances.open
    response = CsatSurveyResponse.find_by!(message: invitation)
    assert_equal 5, response.rating
    assert_equal @user.id, response.assigned_agent_id
    assert_equal attendance.protocol, response.message.content_attributes['branef_protocol']
    CsatSurveys::ChatReply.new(reply).capture!
    assert_equal 1, CsatSurveyResponse.where(message: invitation).count
  end

  def test_a_new_support_request_is_not_consumed_as_a_survey_answer
    incoming('Synthetic earlier request')
    @conversation.update!(status: :open)
    JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic earlier', intent: 'resolve'
    )
    invitation = write_message(:template, nil, 'Synthetic survey', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
                            .merge(CsatSurveys::ChatReply.invitation_attributes(@conversation)))
    reply = incoming('Oi, preciso de outra ajuda')
    refute CsatSurveys::ChatReply.captured?(reply)
    assert_nil invitation.csat_survey_response
    assert_equal reply.id, @conversation.branef_attendances.open.sole.first_message_id
  end

  def test_scope_and_expiration_preserve_the_existing_link_survey
    ENV.delete('BRANEF_CSAT_CHAT_SCOPE')
    incoming('Synthetic unselected request')
    invitation = write_message(:template, nil, 'Synthetic survey', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation))
    assert_includes invitation.webhook_content, '/survey/responses/'
    assert_empty CsatSurveys::ChatReply.invitation_attributes(@conversation)
  end
end
