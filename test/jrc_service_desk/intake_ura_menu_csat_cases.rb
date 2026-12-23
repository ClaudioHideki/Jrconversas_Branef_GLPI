# frozen_string_literal: true

module IntakeUraMenuCsatCases
  def test_nico_guidance_ignores_captured_csat_and_only_the_next_greeting_reenters
    attendance, reply = rated_human_closure
    revision = @conversation.reload.jrc_effect_control_revision
    guide(reply)
    assert_equal revision, @conversation.reload.jrc_effect_control_revision
    assert JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation, attendance)
    assert_empty @conversation.branef_attendances.open
    mirror('incoming', 'oi')
    assert_reentered_after_survey
  end

  def assert_reentered_after_survey
    assert @conversation.reload.pending?
    assert_nil @conversation.team_id
    assert_equal 'entry', @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'state')
    assert_equal 1, @conversation.messages.where(content_type: :input_csat).count
    assert_equal 1, CsatSurveyResponse.where(conversation: @conversation).count
  end

  def test_only_reviewed_nico_entry_from_the_final_csat_can_recover_once
    attendance, reply = rated_human_closure
    repair = reviewed_csat(attendance, reply)
    assert_equal false, JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation, attendance)
    assert repair.call!
    assert JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, attendance.reload)
    assert_raises(ArgumentError) { repair.call! }
    assert @conversation.reload.resolved?
    assert_empty @conversation.branef_attendances.open
    mirror('incoming', 'oi')
    assert @conversation.reload.pending?
  end

  def test_reviewed_nico_entry_cannot_override_a_later_change_even_with_the_same_team
    attendance, reply = rated_human_closure
    repair = reviewed_csat(attendance, reply)
    team = @conversation.team
    @conversation.update!(team: nil)
    @conversation.update!(team: team)
    assert_raises(ArgumentError) { repair.call! }
    assert_equal false, JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, attendance.reload)
    assert_nil attendance.resolution['csat_control_review']
  end

  private

  def rated_human_closure
    original = ENV.fetch('BRANEF_CSAT_CHAT_SCOPE', nil)
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = [@account.id, @inbox.id, @conversation.contact_id].join('/')
    enable_nico_guidance
    attendance = closed_human_attendance(assignee: @user)
    attrs = JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
    attrs.merge!(CsatSurveys::ChatReply.invitation_attributes(@conversation))
    @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :template, content_type: :input_csat,
                                   content: 'Pesquisa', content_attributes: attrs)
    mirror('incoming', '1')
    reply = @conversation.messages.incoming.reorder(id: :desc).first
    assert CsatSurveys::ChatReply.captured?(reply)
    [attendance.reload, reply]
  ensure
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = original
  end

  def reviewed_csat(attendance, reply)
    attendance.update!(state: 'confirmed', remote_id: 123)
    guidance = JrcNico::IntentClassifier.call(reply)
    @conversation.reload.update!(custom_attributes: @conversation.custom_attributes.merge('nico_assistance' => guidance))
    revision = @conversation.reload.jrc_effect_control_revision
    JrcServiceDesk::Intake::CsatControlReview.new(@conversation, protocol: attendance.protocol, reply_id: reply.id, revision: revision)
  end
end
