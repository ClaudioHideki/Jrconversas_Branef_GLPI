# frozen_string_literal: true

module IntakeUraMenuResumeCases
  def test_broker_restart_arms_a_fresh_deadline_without_a_new_customer_message
    attendance = begin_menu
    previous_wait = attendance.resolution.fetch('ura_wait')
    @conversation.update!(status: :open, assignee: @user)
    mirror('incoming', 'Mensagem recebida durante atendimento humano')
    latest_input = @conversation.messages.incoming.maximum(:id)
    @conversation.update!(assignee: nil)

    travel 11.minutes do
      restart_menu
      mirror('outgoing', 'Nova saudação sintética')
      mirror('outgoing', self.class::MENU)
      assert_new_deadline(attendance.reload, previous_wait, latest_input)
    end
    confirm_restart_expiry(attendance)
  end

  private

  def confirm_restart_expiry(attendance)
    deadline = Time.iso8601(attendance.reload.resolution.dig('ura_wait', 'deadline'))
    assert(deadline_jobs(attendance).any? { |job| (job.fetch(:at) - deadline.to_f).abs < 0.001 })
    travel_to(deadline, with_usec: true) { confirm_menu_delivery(attendance) }
  end

  def restart_menu
    @http.post("/api/v1/accounts/#{@account.id}/conversations/#{@conversation.display_id}/toggle_status",
               params: { status: 'pending', jrc_restart_ura: true },
               headers: { 'api_access_token' => @access_token.token }, as: :json)
    assert_equal 200, @http.response.status
  end

  def assert_new_deadline(attendance, previous_wait, latest_input)
    wait = attendance.resolution.fetch('ura_wait')
    assert_equal 'armed', wait.fetch('state')
    assert previous_wait.fetch('episode_key') != wait.fetch('episode_key'), 'the previous bot episode must be replaced'
    assert_equal latest_input, wait.fetch('last_incoming_id')
    assert_in_delta 600, Time.iso8601(wait.fetch('deadline')) - Time.current, 1
    JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
    assert_empty inactivity_demands
  end
end
