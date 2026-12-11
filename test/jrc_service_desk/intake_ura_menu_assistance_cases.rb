# frozen_string_literal: true

module IntakeUraMenuAssistanceCases
  def test_api_mirrors_with_a_broker_webhook_arm_the_menu_after_the_greeting
    @inbox.channel.update!(webhook_url: 'https://broker.example.test/callback')
    mirror('incoming', 'Entrada sintética')
    attendance = @conversation.branef_attendances.open.sole
    mirror('outgoing', 'Saudação sintética com protocolo')
    wait = attendance.reload.resolution.fetch('ura_wait')
    assert_equal @conversation.reload.jrc_effect_control_revision, wait.fetch('revision')
    mirror('outgoing', self.class::MENU)
    assert_equal 'armed', attendance.reload.resolution.dig('ura_wait', 'state')
    scheduled_deadline(attendance)
    assert_equal 2, JrcBrokerWebhookObligation.where(account: @account, inbox_id: @inbox.id).count
  end

  def test_nico_guidance_does_not_cancel_a_waiting_authenticated_menu
    enable_nico_guidance
    mirror('incoming', 'oi')
    incoming = @conversation.messages.incoming.last
    guide(incoming)
    mirror('outgoing', 'Saudação sintética')
    mirror('outgoing', self.class::MENU)
    attendance = @conversation.branef_attendances.open.sole
    assert_guidance_deferred(attendance)
    guide(incoming)
    assert_nil @conversation.reload.custom_attributes['nico_assistance']
    assert_equal 1, deadline_jobs(attendance).size
  end

  def test_nico_guidance_remains_available_after_human_takeover
    enable_nico_guidance
    mirror('incoming', 'Entrada sintética')
    @conversation.update!(status: :open, assignee: @user)
    incoming = @conversation.messages.incoming.last
    guide(incoming)
    assert_equal incoming.id, @conversation.reload.custom_attributes.dig('nico_assistance', 'message_id')
    assert_empty deadline_jobs(@conversation.branef_attendances.open.sole)
  end

  def test_nico_guidance_remains_available_outside_the_selected_pilot
    enable_nico_guidance
    ENV.delete('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    mirror('incoming', 'Entrada sintética')
    incoming = @conversation.messages.incoming.last
    guide(incoming)
    assert_equal incoming.id, @conversation.reload.custom_attributes.dig('nico_assistance', 'message_id')
  end

  def assert_guidance_deferred(attendance)
    assert_equal 'armed', attendance.resolution.dig('ura_wait', 'state')
    assert_nil @conversation.reload.custom_attributes['nico_assistance']
    scheduled_deadline(attendance)
  end

  def enable_nico_guidance
    @account.update!(custom_attributes: @account.custom_attributes.merge('nico_enabled' => true))
  end

  def guide(message)
    fresh = Message.find(message.id)
    JrcNicoListener.instance.message_created(Events::Base.new('message.created', Time.current, message: fresh))
  end
end
