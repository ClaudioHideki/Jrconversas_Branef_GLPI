# frozen_string_literal: true

require_relative 'intake_ura_menu_clock_integration'
require_relative 'branef_native_menu_deadline_integration'

require_relative 'intake_ura_uncategorized_source'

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

  def with_production_scope(value)
    previous = ENV.fetch('BRANEF_URA_INACTIVITY_SCOPE', nil)
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = value
    yield
  ensure
    ENV['BRANEF_URA_INACTIVITY_SCOPE'] = previous
  end

  def scope_identity(account = @account.id, inbox = @inbox.id)
    Struct.new(:account_id, :inbox_id, :contact_id).new(account, inbox, @conversation.contact_id + 1)
  end

  def test_production_scope_accepts_another_contact_only_in_the_selected_account_and_box
    with_production_scope([@account.id, @inbox.id, @test_config.id].join('/')) do
      assert JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, scope_identity)
      assert JrcServiceDesk::Intake::UraInactivity.selected_contact?(scope_identity)
      assert_equal false, JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, scope_identity(@account.id + 1))
      assert_equal false, JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, scope_identity(@account.id, @inbox.id + 1))
    end
  end

  def test_a_malformed_production_scope_does_not_fall_back_to_the_test_contact
    with_production_scope([@account.id, @inbox.id, @test_config.id, 'unexpected'].join('/')) do
      assert_equal false, JrcServiceDesk::Intake::UraInactivity.enabled?(@test_config, @conversation)
      assert_equal false, JrcServiceDesk::Intake::UraInactivity.selected_contact?(@conversation)
    end
  end

  def test_uncategorized_approval_must_be_a_boolean
    route = @test_config.mappings.fetch('ura_inactivity_test').except('category_id').merge('allow_uncategorized' => 'true')
    assert_raises(ArgumentError) { JrcServiceDesk::Intake::UraInactivity.route!(route) }
  end
end

require_relative 'intake_ura_uncategorized_clock_cases'
require_relative 'intake_ura_uncategorized_native_cases'
