# frozen_string_literal: true

module IntakeUraMenuRecoveryCases
  def test_reviewed_nico_entry_recovers_the_original_episode_without_another_message_or_ticket
    attendance, menu = legacy_nico_entry
    message_ids = public_service_message_ids
    travel 11.minutes do
      2.times { recover_menu(attendance, menu) }
      assert_reviewed_menu_armed(attendance, menu, message_ids)
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      demand = inactivity_demands.sole
      assert_confirmed_delivery(attendance, demand)
      assert_recovered_bot_ticket(attendance, demand)
      assert_recovery_replayed(attendance, menu, demand, message_ids)
    end
  end

  def assert_reviewed_menu_armed(attendance, menu, message_ids)
    wait = attendance.reload.resolution.fetch('ura_wait')
    assert_equal 'armed', wait.fetch('state')
    assert_equal menu.id, wait.fetch('menu_id')
    assert_in_delta 600, Time.iso8601(wait.fetch('deadline')) - menu.created_at, 0.001
    assert_equal 1, deadline_jobs(attendance).size
    assert_equal message_ids, public_service_message_ids
  end

  def assert_recovered_bot_ticket(attendance, demand)
    assert_equal 0, @remote.rows.fetch("Ticket/#{demand.remote_id}")['itilcategories_id'].to_i
    assert_equal attendance.protocol, demand.source_context.fetch('branef_protocol')
  end

  def assert_recovery_replayed(attendance, menu, demand, message_ids)
    recover_menu(attendance, menu)
    assert_equal demand.id, inactivity_demands.sole.id
    assert_equal message_ids, public_service_message_ids
  end

  def public_service_message_ids
    @conversation.messages.where(message_type: [:incoming, :outgoing], private: false).pluck(:id)
  end

  def test_menu_recovery_requires_the_reviewed_protocol_and_control_revision
    attendance, menu = legacy_nico_entry
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu, protocol: 'JRC-invalid') }
      assert_raises(ArgumentError) { recover_menu(attendance, menu, control_revision: @conversation.reload.jrc_effect_control_revision + 1) }
      assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_cannot_override_human_takeover_even_when_returned_to_pending
    attendance, menu = legacy_nico_entry
    @conversation.update!(status: :open, assignee: @user)
    @conversation.update!(status: :pending, assignee: nil)
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_rejects_a_customer_reply_or_an_unconfirmed_menu
    attendance, menu = legacy_nico_entry
    travel 11.minutes do
      menu.update!(status: :sent)
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      menu.update!(status: :delivered)
      mirror('incoming', '1')
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_never_advances_a_menu_that_has_not_waited_ten_minutes
    attendance, menu = legacy_nico_entry
    assert_raises(ArgumentError) { recover_menu(attendance, menu) }
    assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
    assert_empty inactivity_demands
  end

  def test_menu_recovery_revalidates_the_original_service_credential
    attendance, menu = legacy_nico_entry
    @access_token.update!(token: SecureRandom.hex(24))
    travel 11.minutes do
      assert_raises(Pundit::NotAuthorizedError) { recover_menu(attendance, menu) }
      assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
      assert_empty inactivity_demands
    end
  end

  def legacy_nico_entry
    @demand.destroy!
    route = @test_config.mappings.deep_dup
    route.fetch('ura_inactivity_test').delete('category_id')
    route.fetch('ura_inactivity_test')['allow_uncategorized'] = true
    @test_config = @test_config.dup
    @test_config.update!(revision: 7, mappings: route)
    select_config(@test_config)
    mirror('incoming', 'oi')
    attendance = @conversation.branef_attendances.open.sole
    incoming = @conversation.messages.find(attendance.first_message_id)
    @conversation.update!(custom_attributes: { 'nico_assistance' => JrcNico::IntentClassifier.call(incoming) })
    legacy_service_message("Protocolo #{attendance.protocol}. Saudação sintética")
    menu = legacy_service_message(self.class::MENU)
    [attendance, menu]
  end

  def legacy_service_message(content)
    @conversation.messages.create!(
      account: @account, inbox: @inbox, message_type: :outgoing, sender: @user, content: content,
      status: :delivered, private: false, content_attributes: { 'jrc_broker_message_id' => SecureRandom.uuid }
    )
  end

  def recover_menu(attendance, menu, protocol: attendance.protocol, control_revision: @conversation.reload.jrc_effect_control_revision)
    JrcServiceDesk::Intake::UraMenuRecovery.new(attendance, protocol: protocol, menu_id: menu.id, control_revision: control_revision).call!
  end
end
