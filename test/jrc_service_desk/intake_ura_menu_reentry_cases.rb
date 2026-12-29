# frozen_string_literal: true

require_relative 'intake_single_thread_cases'
require_relative 'intake_closure_review_cases'

module IntakeUraMenuReentryCases
  include IntakeSingleThreadCases
  include IntakeClosureReviewCases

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

  def test_public_agent_followup_after_resolution_preserves_survey_and_allows_reentry
    previous = closed_human_attendance(assignee: @user)
    survey = @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :template, content_type: :input_csat)
    @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :outgoing, sender: @user, content: 'Orientação final')
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry

    assert reentry.available?(@conversation.reload, previous)
    mirror('incoming', '5', metadata: { in_reply_to: survey.id })
    assert @conversation.reload.resolved?
    mirror('incoming', 'Olá')

    assert @conversation.reload.pending?
    assert_nil @conversation.assignee_id
    assert_nil @conversation.team_id
    assert_operator previous.protocol, :!=, @conversation.branef_attendances.open.sole.protocol
    assert_equal [survey.id], @conversation.messages.input_csat.pluck(:id)
  end

  def test_private_agent_followup_still_invalidates_the_closure
    previous = closed_human_attendance(assignee: @user)
    reentry = JrcServiceDesk::Intake::ResolvedMenuReentry
    attributes = { account: @account, inbox: @inbox, message_type: :outgoing, sender: @user, content: 'Nota interna' }
    @conversation.messages.create!(**attributes, private: true)
    assert_equal false, reentry.available?(@conversation.reload, previous)
    @conversation.messages.create!(**attributes, content: 'Orientação final')
    assert_equal false, reentry.available?(@conversation.reload, previous)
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
