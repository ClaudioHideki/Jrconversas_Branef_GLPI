# frozen_string_literal: true

module IntakeUraMenuAssistanceCases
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
