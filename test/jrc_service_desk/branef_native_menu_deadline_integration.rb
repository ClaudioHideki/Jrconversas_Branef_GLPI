# frozen_string_literal: true

require_relative 'glpi_test_helper'
require_relative 'intake_source_fixture'
require 'active_support/testing/time_helpers'

class BranefNativeMenuDeadlineIntegrationTest < GlpiIntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  ENV_KEYS = %w[BRANEF_GLPI_RESOLUTION_ACCOUNT_ID BRANEF_GLPI_RESOLUTION_INBOX_IDS BRANEF_URA_PROTOCOL_SCOPE BRANEF_URA_INACTIVITY_TEST_SCOPE
                FRONTEND_URL JRC_FLOWS_ENABLED].freeze

  def setup
    super
    @previous = ENV.to_h.slice(*ENV_KEYS)
    @conversation = native_conversation
    @inbox = @conversation.inbox
    config = setup_scope
    @first = native_input
    @attendance = @conversation.branef_attendances.open.sole
    @run = seeded_waiting_run
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, config.id, @conversation.contact_id].join('/')
  end

  def seeded_waiting_run
    ENV['FRONTEND_URL'] = 'https://native-flow.example.invalid'
    ENV['JRC_FLOWS_ENABLED'] = 'true'
    @account.enable_features!('jrc_flows')
    settings = { 'inbox_ids' => [@inbox.id], 'branef_ura_version' => 1, 'branef_first_input_id' => 'first' }
    attrs = { account_id: @account.id, created_by_id: @user.id, name: 'Synthetic URA', status: 'active', settings: settings, graph: {} }
    id = JrcFlow.insert!(attrs, returning: [:id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    flow = JrcFlow.find(id)
    flow.runs.create!(account: @account, conversation: @conversation, graph: flow.graph, settings: settings.merge('_flow_version' => flow.lock_version),
                      variables: { 'branef_protocol' => @attendance.protocol }, node_id: 'first', status: 'waiting',
                      event_key: "branef-entry:#{@first.id}", last_message_id: @first.id)
  end

  def admit_approved
    config = setup_scope(category_id: 10, revision: 2)
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, config.id, @conversation.contact_id].join('/')
    @connection.update!(primary_source: true)
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: @member, active: true)
    arm_confirmed_menu
    travel 11.minutes do
      2.times { JrcFlows::BranefMenuDeadline.new(@run).expire }
      assert_equal 'admitted', wait.fetch('state')
    end
    JrcServiceDesk::IntakeDemand.where(conversation: @conversation).sole
  end

  def test_approved_native_category_creates_and_solves_once_under_the_same_protocol
    demand = admit_approved
    remote = IntakeGlpiSource.new
    remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'Synthetic origin', 'is_deleted' => 0 }
    remote.rows['ITILCategory/10'] = { 'id' => 10, 'name' => 'Synthetic', 'entities_id' => 0, 'is_recursive' => 1, 'is_request' => 1,
                                       'is_incident' => 1, 'tickettemplates_id_demand' => 0, 'tickettemplates_id_incident' => 0 }
    JrcServiceDesk::Glpi::Client.stub(:new, remote) { 2.times { JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id) } }
    assert_equal 'confirmed', demand.reload.state, demand.error_code
    assert_includes remote.rows.fetch("Ticket/#{demand.remote_id}").fetch('name'), @attendance.protocol
    assert_equal %w[ticket.create ticket.solve], JrcServiceDesk::GlpiCommand.where(account: @account).order(:id).pluck(:operation).sort
    assert @conversation.reload.resolved?
    assert JrcServiceDesk::Intake::Notification.owns_conversation?(@conversation)
    travel 1.minute do
      next_message = native_input('Synthetic new request after automatic closure')
      assert_equal next_message.id, @conversation.branef_attendances.open.sole.first_message_id
      refute JrcServiceDesk::Intake::Notification.owns_conversation?(@conversation)
    end
  end

  def test_ownership_change_after_native_admission_prevents_glpi_writes
    demand = admit_approved
    @conversation.update!(assignee_id: @user.id)
    JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
    assert_equal 'rejected', demand.reload.state
    assert_empty JrcServiceDesk::GlpiCommand.where(account: @account)
  end

  def teardown
    ENV_KEYS.each { |name| ENV[name] = @previous[name] }
    super
  end

  def test_confirmed_menu_waits_ten_minutes_and_duplicate_wake_never_creates_a_demand_without_category
    menu = make_menu('channel_processed', source_id: "wamid.#{SecureRandom.uuid}")
    JrcFlows::BranefUraLifecycle.wait_for_menu(@run, menu)
    JrcFlows::BranefUraLifecycle.menu_delivered(menu)
    deadline = Time.iso8601(wait.fetch('deadline'))
    travel_to(deadline - 1.second, with_usec: true) { JrcFlows::BranefMenuDeadline.new(@run).expire }
    assert_equal 'armed', wait.fetch('state')

    travel_to(deadline, with_usec: true) { 2.times { JrcFlows::BranefMenuDeadline.new(@run).expire } }
    assert_equal 'category_pending', wait.fetch('state')
    assert_equal menu.id, wait.fetch('menu_id')
    assert @conversation.reload.pending?
    assert_empty JrcServiceDesk::IntakeDemand.where(conversation: @conversation)
    assert_empty JrcServiceDesk::GlpiCommand.where(account: @account)
  end

  def test_menu_not_confirmed_by_meta_never_becomes_customer_inactivity
    JrcFlows::BranefUraLifecycle.wait_for_menu(@run, make_menu('unknown'))
    travel 11.minutes do
      JrcFlows::BranefMenuDeadline.new(@run).expire
      assert_equal 'menu_delivery_unconfirmed', wait.fetch('state')
      assert_empty JrcServiceDesk::IntakeDemand.where(conversation: @conversation)
    end
  end

  def test_late_channel_acceptance_gives_customer_ten_full_minutes
    menu = make_menu('queued')
    JrcFlows::BranefUraLifecycle.wait_for_menu(@run, menu)
    created = menu.created_at
    travel_to(created + 11.minutes) do
      JrcFlows::BranefMenuDeadline.new(@run).expire
      assert_equal 'menu_delivery_unconfirmed', wait.fetch('state')
      menu.update!(source_id: "wamid.#{SecureRandom.uuid}", content_attributes: menu.content_attributes.merge('jrc_flow_delivery' => 'channel_processed'))
      JrcFlows::BranefUraLifecycle.menu_delivered(menu)
      assert_equal 'armed', wait.fetch('state')
      assert_equal Time.current + 10.minutes, @run.reload.wake_at
    end
    travel_to(created + 20.minutes) do
      JrcFlows::BranefMenuDeadline.new(@run).expire
      assert_equal 'armed', wait.fetch('state')
    end
  end

  def arm_confirmed_menu
    menu = make_menu('channel_processed', source_id: "wamid.#{SecureRandom.uuid}")
    JrcFlows::BranefUraLifecycle.wait_for_menu(@run, menu)
    JrcFlows::BranefUraLifecycle.menu_delivered(menu)
  end

  def test_takeover_and_return_to_pending_invalidates_the_old_clock
    arm_confirmed_menu
    @conversation.update!(status: :open, assignee: @user)
    @conversation.update!(status: :pending, assignee: nil)
    travel 11.minutes do
      JrcFlows::BranefMenuDeadline.new(@run).expire
      assert_equal 'cancelled', wait.fetch('state')
    end
  end

  def test_saved_customer_reply_cancels_inactivity_before_its_flow_job_is_dispatched
    arm_confirmed_menu
    native_input
    travel 11.minutes do
      JrcFlows::BranefMenuDeadline.new(@run).expire
      assert_equal 'cancelled', wait.fetch('state')
      assert_empty JrcServiceDesk::IntakeDemand.where(conversation: @conversation)
    end
  end

  def test_dispatch_duplicate_menu_wake_and_classified_handoff_without_broker
    flow = @run.flow
    @run.destroy!
    team = @account.teams.create!(name: 'Synthetic support')
    configure_journey(team, flow)
    @conversation.open!
    2.times { dispatch(@first) }
    run = flow.runs.sole
    assert_equal 'waiting', run.status, run.error
    assert @conversation.reload.pending?
    assert_equal 'armed', wait.fetch('state')
    menu = @conversation.messages.outgoing.sole
    assert_includes menu.content, @attendance.protocol
    assert_includes menu.content, '1 - Suporte'
    assert_equal menu.id, wait.fetch('menu_id')
    JrcFlows::Delivery.new(menu).perform { menu.update!(source_id: "wamid.#{SecureRandom.uuid}") }
    assert JrcFlows::BranefUraLifecycle.confirmed_menu?(menu.reload, run.id, 'first')

    reply = native_input('1')
    travel 11.minutes do
      JrcFlows::ResumeJob.perform_now(run.id, run.reload.wake_version)
      assert_equal 'completed', run.reload.status, run.error
      dispatch(reply)
    end
    assert_equal 'completed', run.reload.status, run.error
    assert_equal team.id, @conversation.reload.team_id
    assert_includes @conversation.label_list, 'admin-sisvisa'
    assert_equal 'access', @attendance.reload.resolution.dig('ura_route', 'selectors', 'subject')
    assert_operator @attendance.resolution.dig('human_handoff', 'after_message_id'), :>=, reply.id
    assert_equal 'cancelled', wait.fetch('state')
    assert_empty JrcServiceDesk::IntakeDemand.where(conversation: @conversation)
  end

  def dispatch(message)
    JrcFlows::DispatchJob.perform_now(@account.id, @conversation.id, 'message_created', "message:#{message.id}", message.id)
  end

  def configure_journey(team, flow)
    selection = { 'system' => 'sisvisa', 'profile' => 'agente_da_visa', 'location' => 'south', 'reason' => 'question', 'subject' => 'access' }
    catalogue = JSON.parse(File.read(File.join(__dir__, 'fixtures/intake_catalogue.json')))
    system = catalogue.fetch('systems').first
    system['code'] = selection.fetch('system')
    system.fetch('profiles').first['code'] = selection.fetch('profile')
    JrcServiceDesk::IntakeConfiguration.create!(account: @account, inbox: @inbox, revision: 3, created_by_account_user: @member,
                                                mode: 'on_handoff', enabled: true, current: true, remote_writes_enabled: true,
                                                catalogue: catalogue, mappings: { 'routes' => [selection.merge('category_id' => 10)] })
    @account.labels.create!(title: 'admin-sisvisa', color: '#EB144C')
    settings = flow.settings.merge('trigger' => 'message_created', 'pause_on_agent' => true, 'pause_on_team' => true)
    flow.update_columns(graph: journey_graph(team, selection), settings: settings) # rubocop:disable Rails/SkipsModelValidations
  end

  def journey_graph(team, selection)
    options = [{ value: '1', label: 'Suporte' }].to_json
    prompt = { text: 'Escolha', greeting: 'Protocolo {{branef_protocol}}', variable: 'choice', error: 'Tente novamente', attempts: 3,
               timeout: 600, options: options }
    definitions = [['start', 'start', {}], ['first', 'branef_menu', prompt]]
    selection.each { |key, value| definitions << [key, 'variable', { variable: "branef_#{key}", value: value }] }
    definitions << ['route', 'assign', { team_id: team.id }]
    nodes = definitions.map { |id, type, data| { id: id, type: type, label: id, data: data } }
    edges = nodes.each_cons(2).map { |source, target| { source: source[:id], target: target[:id], port: source[:id] == 'first' ? 'option-1' : 'next' } }
    { nodes: nodes, edges: edges }
  end

  def native_input(content = 'Synthetic customer input')
    message = @conversation.messages.build(account: @account, inbox: @inbox, message_type: :incoming, sender: @conversation.contact,
                                           source_id: "wamid.#{SecureRandom.uuid}", content: content)
    message.branef_provider_time = 1.second.ago
    message.branef_route_digest = JrcServiceDesk::BranefNativeInput.route_digest(@conversation)
    message.save!
    message
  end

  def native_conversation
    # Seed only the local Cloud channel row. Provider configuration validation would contact Meta.
    attributes = { account_id: @account.id, phone_number: "+#{SecureRandom.random_number(10**14)}", provider: 'whatsapp_cloud',
                   provider_config: { 'phone_number_id' => SecureRandom.hex(8) } }
    id = Channel::Whatsapp.insert!(attributes, returning: [:id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    inbox = Inbox.create!(account: @account, channel: Channel::Whatsapp.find(id), name: 'Native test')
    contact = Contact.create!(account: @account, name: 'Synthetic contact')
    binding = ContactInbox.create!(inbox: inbox, contact: contact, source_id: "US.ENT.#{SecureRandom.hex(12)}")
    Conversation.create!(inbox: inbox, account: @account, contact: contact, contact_inbox: binding, status: :pending)
  end

  def setup_scope(category_id: nil, revision: 1)
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = @account.id.to_s
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = @inbox.id.to_s
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = "#{@account.id}/#{@inbox.id}"
    catalogue = JSON.parse(File.read(File.join(__dir__, 'fixtures/intake_catalogue.json')))
    JrcServiceDesk::IntakeConfiguration.create!(
      account: @account, inbox: @inbox, revision: revision, created_by_account_user: @member, mode: 'on_handoff',
      enabled: true, remote_writes_enabled: true, current: false, catalogue: catalogue,
      mappings: { 'ura_inactivity_test' => { 'entity_id' => 0, 'type' => 2, 'priority' => 2, 'request_type_id' => 8, 'category_id' => category_id }.compact }
    )
  end

  def make_menu(phase, source_id: nil)
    @conversation.messages.create!(account: @account, inbox: @inbox, message_type: :outgoing, content: 'Menu sintético', source_id: source_id,
                                   content_attributes: { jrc_flow_run_id: @run.id, jrc_flow_node_id: @run.node_id, jrc_flow_delivery: phase })
  end

  def wait = @attendance.reload.resolution.fetch(JrcFlows::BranefMenuDeadline::KEY)
end
