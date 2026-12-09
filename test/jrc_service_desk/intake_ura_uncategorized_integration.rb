# frozen_string_literal: true

require_relative 'intake_ura_menu_clock_integration'
require_relative 'branef_native_menu_deadline_integration'

class InactivityMandatoryCategorySource < IntakeGlpiSource
  def initialize
    super
    rows['Entity/0']['tickettemplates_id'] = 9
    rows['TicketTemplate/9'] = { 'id' => 9, 'name' => 'Synthetic mandatory category', 'entities_id' => 0, 'is_recursive' => 1 }
  end

  def collection(path, *)
    return [{ 'id' => 1, 'tickettemplates_id' => 9, 'num' => 7 }] if path == 'TicketTemplate/9/TicketTemplateMandatoryField/'

    super
  end
end

class IntakeUraInactivityIntegrationTest
  def authorize_uncategorized_inactivity
    mappings = @test_config.mappings.deep_dup
    route = mappings.fetch('ura_inactivity_test')
    route.delete('category_id')
    route['allow_uncategorized'] = true
    @test_config = @test_config.dup
    @test_config.update!(revision: 6, mappings: mappings)
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, @test_config.id, @conversation.contact_id].join('/')
  end

  def test_explicit_uncategorized_inactivity_creates_and_solves_one_ticket
    authorize_uncategorized_inactivity
    demand = admit
    repeat_delivery(demand)
    assert_equal 'confirmed', demand.reload.state, demand.error_code
    ticket = @remote.rows.fetch("Ticket/#{demand.remote_id}")
    assert_equal 5, ticket.fetch('status')
    assert_equal 0, ticket['itilcategories_id'].to_i
    assert_includes ticket.fetch('content'), 'robô'
    assert_resolved_without_handoff
    assert_solution_and_link(demand)
  end

  def test_uncategorized_permission_does_not_bypass_a_mandatory_glpi_category
    authorize_uncategorized_inactivity
    @remote = InactivityMandatoryCategorySource.new
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'Synthetic origin', 'is_deleted' => 0 }
    demand = admit
    repeat_delivery(demand)
    assert_equal 'rejected', demand.reload.state
    assert_equal 'ura_template_requires_classification', demand.error_code
    assert_empty @remote.writes
    assert @conversation.reload.pending?
  end

  def test_production_scope_accepts_another_contact_only_in_the_selected_account_and_box
    previous = ENV['BRANEF_URA_INACTIVITY_SCOPE']
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = [@account.id, @inbox.id, @test_config.id].join('/')
    identity = Struct.new(:account_id, :inbox_id, :contact_id)
    same_box = identity.new(@account.id, @inbox.id, @conversation.contact_id + 1)
    assert JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, same_box)
    assert JrcServiceDesk::Intake::UraInactivity.selected_contact?(same_box)
    refute JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, identity.new(@account.id + 1, @inbox.id, same_box.contact_id))
    refute JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, identity.new(@account.id, @inbox.id + 1, same_box.contact_id))
  ensure
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = previous
  end

  def test_a_malformed_production_scope_does_not_fall_back_to_the_test_contact
    previous = ENV['BRANEF_URA_INACTIVITY_SCOPE']
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = [@account.id, @inbox.id, @test_config.id, 'unexpected'].join('/')
    refute JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, @conversation)
    refute JrcServiceDesk::Intake::UraInactivity.selected_contact?(@conversation)
  ensure
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = previous
  end

  def test_uncategorized_approval_must_be_a_boolean
    route = @test_config.mappings.fetch('ura_inactivity_test').except('category_id').merge('allow_uncategorized' => 'true')
    assert_raises(ArgumentError) { JrcServiceDesk::Intake::UraInactivity.route!(route) }
  end
end

class IntakeUraMenuClockIntegrationTest
  def test_explicit_uncategorized_clock_waits_full_deadline_and_creates_once
    authorize_uncategorized_inactivity
    attendance = begin_menu
    deadline = scheduled_deadline(attendance)
    travel_to(deadline - 1.second, with_usec: true) do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_empty inactivity_demands
    end
    travel_to(deadline, with_usec: true) do
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      assert_confirmed_delivery(attendance, inactivity_demands.sole)
      ticket = @remote.rows.fetch("Ticket/#{inactivity_demands.sole.remote_id}")
      assert_equal 0, ticket['itilcategories_id'].to_i
      assert_equal 5, ticket.fetch('status')
    end
  end
end

class BranefNativeMenuDeadlineIntegrationTest
  def test_native_confirmed_menu_with_explicit_uncategorized_approval_creates_once
    original = setup_scope(revision: 2)
    config = original.dup
    route = original.mappings.fetch('ura_inactivity_test').merge('allow_uncategorized' => true)
    config.update!(revision: 3, mappings: { 'ura_inactivity_test' => route })
    previous_production_scope = ENV['BRANEF_URA_INACTIVITY_SCOPE']
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = [@account.id, @inbox.id, config.id].join('/')
    ENV.delete('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    @connection.update!(primary_source: true)
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: @member, active: true)
    arm_confirmed_menu
    travel 11.minutes do
      2.times { JrcFlows::BranefMenuDeadline.new(@run).expire }
      assert_equal 'admitted', wait.fetch('state')
    end
    demand = JrcServiceDesk::IntakeDemand.where(conversation: @conversation).sole
    remote = IntakeGlpiSource.new
    remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'Synthetic origin', 'is_deleted' => 0 }
    JrcServiceDesk::Glpi::Client.stub(:new, remote) { 2.times { JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id) } }
    assert_equal 'confirmed', demand.reload.state, demand.error_code
    ticket = remote.rows.fetch("Ticket/#{demand.remote_id}")
    assert_equal 5, ticket.fetch('status')
    assert_equal 0, ticket['itilcategories_id'].to_i
    assert_includes ticket.fetch('name'), @attendance.protocol
    assert_equal %w[ticket.create ticket.solve], JrcServiceDesk::GlpiCommand.where(account: @account).order(:id).pluck(:operation).sort
    assert @conversation.reload.resolved?
  ensure
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = previous_production_scope
  end
end
