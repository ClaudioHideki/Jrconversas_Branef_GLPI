# frozen_string_literal: true

module IntakeClosureReviewCases
  def test_two_live_inputs_before_the_first_menu_keep_one_protocol_and_deadline
    mirror('incoming', 'Oi')
    mirror('incoming', 'Preciso de suporte')
    latest = @conversation.messages.incoming.maximum(:id)
    mirror('outgoing', self.class::MENU)
    current = @conversation.branef_attendances.open.sole
    assert_equal latest, current.resolution.dig('ura_wait', 'last_incoming_id')
    assert_equal 'armed', current.resolution.dig('ura_wait', 'state')
    assert_equal 1, deadline_jobs(current).size
  end

  def review_closure(cycle)
    JrcServiceDesk::Intake::MenuClosureReview.record!(
      @conversation,
      attendance_id: cycle&.id, revision: @conversation.jrc_effect_control_revision,
      message_id: @conversation.messages.maximum(:id), reason: 'reviewed historical resolution'
    )
  end

  def prepare_legacy_resolution
    select_config(configuration_without_category)
    @conversation.update!(team: @account.teams.create!(name: 'Legacy'), status: :resolved)
    @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :activity, content: 'Resolved')
    @conversation.reload
  end

  def review_without_sending
    prepare_legacy_resolution
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    assert_equal false, reentry.available?(@conversation, nil)
    count = @conversation.messages.count
    review_closure(nil)
    assert_equal count, @conversation.messages.count
    assert @conversation.reload.team_id
    assert reentry.available?(@conversation, nil)
  end

  def test_review_does_not_send_and_only_next_customer_input_releases_historical_assignment
    review_without_sending
    mirror('incoming', 'oi')
    assert @conversation.reload.pending?
    assert_nil @conversation.team_id
    assert_equal 'entry', @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'state')
  end

  def test_review_is_bound_to_revision_and_closed_cycle
    previous = closed_human_attendance(assignee: @user)
    previous.update!(resolution: previous.resolution.except('closed_control'), state: 'closed')
    @conversation.reload
    review_closure(previous)
    assert JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, previous)
    @conversation.update!(assignee: nil)
    @conversation.update!(assignee: @user)
    assert_equal false, JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, previous)
    @conversation.update!(status: :open)
    assert_raises(ArgumentError) { review_closure(previous) }
  end

  def test_public_agent_followup_after_resolution_preserves_survey_and_allows_reentry
    previous = closed_human_attendance(assignee: @user)
    survey = @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :template, content_type: :input_csat)
    agent_followup
    assert JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, previous)

    mirror('incoming', '5', metadata: { in_reply_to: survey.id })
    assert @conversation.reload.resolved?
    mirror('incoming', 'Olá')

    assert_new_protocol_and_single_survey(previous, survey)
  end

  def test_private_agent_followup_still_invalidates_the_closure
    previous = closed_human_attendance(assignee: @user)
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    agent_followup(private_note: true)
    assert_equal false, reentry.available?(@conversation.reload, previous)
    agent_followup
    assert_equal false, reentry.available?(@conversation.reload, previous)
  end

  def agent_followup(private_note: false)
    @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :outgoing, sender: @user,
                                   private: private_note, content: 'Orientação final')
  end

  def assert_new_protocol_and_single_survey(previous, survey)
    assert @conversation.reload.pending?
    assert_nil @conversation.assignee_id
    assert_nil @conversation.team_id
    assert_operator previous.protocol, :!=, @conversation.branef_attendances.open.sole.protocol
    assert_equal [survey.id], @conversation.messages.input_csat.pluck(:id)
  end
end
