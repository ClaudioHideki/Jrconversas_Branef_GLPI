# frozen_string_literal: true

class BranefNativeMenuDeadlineIntegrationTest
  def uncategorized_native_configuration
    original = setup_scope(revision: 2)
    config = original.dup
    route = original.mappings.fetch('ura_inactivity_test').merge('allow_uncategorized' => true)
    config.update!(revision: 3, mappings: { 'ura_inactivity_test' => route })
    config
  end

  def test_native_confirmed_menu_with_explicit_uncategorized_approval_creates_once
    previous_production_scope = ENV.fetch('BRANEF_URA_INACTIVITY_SCOPE', nil)
    config = uncategorized_native_configuration
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = [@account.id, @inbox.id, config.id].join('/')
    ENV.delete('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    @connection.update!(primary_source: true)
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: @member, active: true)
    arm_confirmed_menu
    expire_uncategorized_native_menu
    verify_uncategorized_native_delivery
  ensure
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = previous_production_scope
  end

  def expire_uncategorized_native_menu
    travel 11.minutes do
      2.times { JrcFlows::BranefMenuDeadline.new(@run).expire }
      assert_equal 'admitted', wait.fetch('state')
    end
  end

  def verify_uncategorized_native_delivery
    demand = JrcServiceDesk::IntakeDemand.where(conversation: @conversation).sole
    remote = deliver_uncategorized_native(demand)
    assert_equal 'confirmed', demand.reload.state, demand.error_code
    assert_uncategorized_native_ticket(remote.rows.fetch("Ticket/#{demand.remote_id}"))
    assert_equal %w[ticket.create ticket.solve], JrcServiceDesk::GlpiCommand.where(account: @account).order(:id).pluck(:operation).sort
    assert @conversation.reload.resolved?
  end

  def deliver_uncategorized_native(demand)
    remote = IntakeGlpiSource.new
    remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'Synthetic origin', 'is_deleted' => 0 }
    JrcServiceDesk::Glpi::Client.stub(:new, remote) { 2.times { JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id) } }
    remote
  end

  def assert_uncategorized_native_ticket(ticket)
    assert_equal 5, ticket.fetch('status')
    assert_equal 0, ticket['itilcategories_id'].to_i
    assert_includes ticket.fetch('name'), @attendance.protocol
  end
end
