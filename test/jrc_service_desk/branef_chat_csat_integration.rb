# frozen_string_literal: true

require_relative 'branef_resolution_integration'

class BranefChatCsatIntegrationTest < BranefResolutionIntegrationTest
  def teardown
    ENV.delete('BRANEF_CSAT_CHAT_SCOPE')
    super
  end

  def test_customer_rates_in_chat_without_a_new_attendance_and_native_csat_keeps_the_protocol
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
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
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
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

  def test_an_expired_invitation_does_not_take_a_new_message_as_a_score
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
    incoming('Synthetic expired attendance')
    @conversation.update!(status: :open)
    JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic expired', intent: 'resolve'
    )
    invitation = write_message(:template, nil, 'Synthetic expired survey', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation).merge(
        'branef_csat_chat' => true, 'branef_csat_expires_at' => 1.second.ago.iso8601))
    reply = incoming('4')
    refute CsatSurveys::ChatReply.captured?(reply)
    assert_nil invitation.csat_survey_response
    assert_equal reply.id, @conversation.branef_attendances.open.sole.first_message_id
  end

  def test_the_native_score_is_appended_once_to_the_same_glpi_ticket
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
    incoming('Synthetic scored attendance')
    @conversation.update!(status: :open, assignee: @user)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Synthetic scored request')
      invitation = write_message(:template, nil, 'Synthetic survey', content_type: :input_csat,
        content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
                              .merge(CsatSurveys::ChatReply.invitation_attributes(@conversation)))
      incoming('5')
      response = CsatSurveyResponse.find_by!(message: invitation)
      2.times { CsatSurveys::ChatSyncJob.perform_now(response.id) }
      followups = @remote.writes.select { |verb, type, *| verb == :post && type == 'ITILFollowup' }
      assert_equal 1, ticket_creations.size
      assert_equal 1, followups.size
      assert_includes followups.last.last.fetch('content'), attendance.protocol
      assert_includes followups.last.last.fetch('content'), '5/5'
      assert_equal 5, @remote.rows.fetch("Ticket/#{attendance.remote_id}")['status']
    end
  end
end
