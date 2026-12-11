# frozen_string_literal: true

module IntakeUraMenuRecoveryFixture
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

  def recover_menu(attendance, menu, protocol: attendance.protocol, control_revision: @conversation.reload.jrc_effect_control_revision, **review)
    JrcServiceDesk::Intake::UraMenuRecovery.new(attendance, protocol: protocol, menu_id: menu.id, control_revision: control_revision, **review).call!
  end
end
