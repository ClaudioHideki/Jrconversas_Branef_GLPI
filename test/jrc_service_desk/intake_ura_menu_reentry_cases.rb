# frozen_string_literal: true

require_relative 'intake_single_thread_cases'

module IntakeUraMenuReentryCases
  include IntakeSingleThreadCases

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
      @conversation, attendance_id: cycle&.id, revision: @conversation.jrc_effect_control_revision,
      message_id: @conversation.messages.maximum(:id), reason: 'reviewed historical resolution'
    )
  end

  def test_review_does_not_send_and_only_next_customer_input_releases_historical_assignment
    select_config(configuration_without_category)
    @conversation.update!(team: @account.teams.create!(name: 'Legacy'), status: :resolved)
    @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :activity, content: 'Resolved')
    @conversation.reload
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    refute reentry.available?(@conversation, nil)
    count = @conversation.messages.count
    review_closure(nil)
    assert_equal count, @conversation.messages.count
    assert @conversation.reload.team_id
    assert reentry.available?(@conversation, nil)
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
    refute JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, previous)
    @conversation.update!(status: :open)
    assert_raises(ArgumentError) { review_closure(previous) }
  end

  def test_resolved_human_queue_reenters_the_pilot_on_a_new_public_greeting
    select_config(configuration_without_category)
    previous = closed_human_attendance
    mirror('incoming', 'oi')
    current = @conversation.branef_attendances.open.sole
    assert @conversation.reload.pending?, 'a nova entrada deve voltar para a URA'
    assert_nil @conversation[:team_id]
    assert_operator previous.protocol, :!=, current.protocol
    mirror('outgoing', self.class::MENU)
    deadline = scheduled_deadline(current.reload)
    travel_to(deadline, with_usec: true) do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(current.id)
      assert_waiting_for_category(current)
    end
  end

  def test_private_historical_and_survey_replies_do_not_reopen_a_resolved_pilot
    mirror('incoming', 'Primeira entrada')
    @conversation.resolved!
    survey = @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :template, content_type: :input_csat, content: 'Pesquisa')
    mirror('incoming', 'Nota privada', private_note: true)
    mirror('incoming', 'Espelho histórico', metadata: { jrc_broker_historical: true })
    mirror('incoming', '5', metadata: { submitted_values: { csat_survey_response: { rating: 5 } } })
    mirror('incoming', '5', metadata: { in_reply_to: survey.id })
    assert @conversation.reload.resolved?
    assert_empty @conversation.branef_attendances.open
    mirror('incoming', 'oi')
    assert @conversation.reload.pending?
    assert_equal 'entry', @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'state')
  end

  def test_public_entry_during_an_open_human_queue_preserves_ownership
    team = @account.teams.create!(name: 'Equipe ativa')
    @conversation.update!(status: :open, team: team)
    mirror('incoming', 'oi')
    assert @conversation.reload.open?
    assert_equal team.id, @conversation.team_id
    assert_nil @conversation.branef_attendances.open.sole.resolution['ura_wait']
  end

  def test_exact_menu_after_an_unexplained_control_change_records_why_the_clock_stayed_off
    mirror('incoming', 'Entrada sintética')
    @conversation.update!(custom_attributes: { 'review' => 'synthetic' })
    mirror('outgoing', self.class::MENU)
    attendance = @conversation.branef_attendances.open.sole
    wait = attendance.resolution.fetch('ura_wait')
    check = wait.fetch('menu_check')
    assert_equal 'control_revision_changed', check.fetch('reason')
    assert_operator check.fetch('message_id'), :>, attendance.first_message_id
    assert_operator check.fetch('observed_revision'), :>, check.fetch('expected_revision')
    assert_nil wait['deadline']
    assert_empty deadline_jobs(attendance)
    assert_empty inactivity_demands
  end

  def test_named_agent_from_the_canonical_close_is_released_for_the_next_greeting
    previous = closed_human_attendance(assignee: @user)
    assert_named_closure(previous)
    assert JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, previous)
    mirror('incoming', 'oi')
    assert @conversation.reload.pending?
    assert_equal false, JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation, previous)
    assert_nil @conversation.assignee_id
    assert_nil @conversation.team_id
    assert_equal 'entry', @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'state')
  end

  def test_assignment_changed_after_close_is_preserved_even_when_returned_to_the_same_user
    previous = closed_human_attendance(assignee: @user)
    @conversation.update!(assignee: nil)
    @conversation.update!(assignee: @user)
    assert_equal false, JrcServiceDesk::Intake::ResolvedMenuReentry.available?(@conversation.reload, previous)
    mirror('incoming', 'oi')
    assert_equal @user.id, @conversation.reload.assignee_id
    assert_nil @conversation.branef_attendances.open.sole.resolution['ura_wait']
  end

  def assert_named_closure(previous)
    jobs = ActiveJob::Base.queue_adapter.enqueued_jobs
    count = jobs.count { |job| job[:job] == JrcServiceDesk::BranefResolutionJob && job[:args] == [previous.id] }
    assert_equal 1, count
    assert_equal @user.id, @conversation.reload.assignee_id
    assert_equal @user.id, previous.resolution.dig('closed_control', 'assignee_id')
  end

  def closed_human_attendance(assignee: nil)
    mirror('incoming', 'Primeira entrada')
    previous = @conversation.branef_attendances.open.sole
    team = @account.teams.create!(name: 'Equipe de teste')
    team.team_members.create!(user: assignee) if assignee
    @conversation.update!(status: :open, team: team, assignee: assignee)
    assert_equal assignee.id, @conversation.reload.assignee_id if assignee
    @configuration.update!(current: false)
    @delivery_configuration.update!(current: true)
    JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).close(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Atendimento sintético'
    )
    assert previous.reload.closed_at
    previous
  end
end
