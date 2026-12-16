# frozen_string_literal: true

module IntakeUraMenuClosureCases
  def test_invalid_option_before_initial_menu_still_starts_the_clock
    @inbox.channel.update!(webhook_url: 'https://broker.example.test/callback')
    mirror('incoming', 'oi')
    mirror('outgoing', "Opção inválida. Responda com o número de uma das opções.\n#{self.class::MENU}")
    attendance = @conversation.branef_attendances.open.sole
    wait = attendance.resolution.fetch('ura_wait')
    assert_equal 'armed', wait.fetch('state')
    travel_to(Time.iso8601(wait.fetch('deadline')), with_usec: true) { confirm_menu_delivery(attendance) }
    assert attendance.reload.resolution['closed_control']
    assert_closure_delivery(attendance, wait)
    assert_separate_cycle(attendance)
  end

  def assert_separate_cycle(attendance)
    mirror('incoming', 'oi')
    current = @conversation.branef_attendances.open.sole
    assert_operator attendance.protocol, :!=, current.protocol
    assert @conversation.reload.pending?
    assert_nil JrcServiceDesk::BranefBotClosureJob.perform_now(attendance.id)
  end

  def assert_closure_delivery(attendance, wait)
    jobs = ActiveJob::Base.queue_adapter.enqueued_jobs
    assert_equal 1, (jobs.count { |job| job[:job] == JrcServiceDesk::BranefBotClosureJob && job[:args] == [attendance.id] })
    assert_callback_payload(attendance.id, wait.fetch('episode_key'))
  end

  def assert_callback_payload(id, key)
    calls = []
    callback = ->(_url, body, kind, **opts) { calls << [body, kind, opts[:delivery_id]] }
    Webhooks::Trigger.stub(:execute, callback) do
      JrcServiceDesk::BranefBotClosureJob.perform_now(id)
    end
    body, kind, delivery = calls.sole
    assert_equal 'conversation_status_changed', body.fetch(:event)
    assert_equal 'resolved', body.fetch(:status)
    assert_equal @conversation.display_id, body.fetch(:id)
    assert_equal :api_inbox_webhook, kind
    assert_equal key, delivery
  end
end
