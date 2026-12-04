# frozen_string_literal: true

require 'minitest/autorun'
require 'active_support'
require 'active_support/core_ext/object/blank'
require 'active_support/core_ext/time'

module JrcFlows; end unless defined?(JrcFlows)
require_relative '../../app/services/jrc_flows/branef_ura_lifecycle'
require_relative '../../app/services/jrc_flows/branef_ura_turns'

class BranefNativeMenuTurnTest < Minitest::Test
  Run = Struct.new(:settings, :status, :wake_version, :wake_at, :node_id, :last_message_id)
  Menu = Struct.new(:id, :source_id, :content_attributes, :status)
  Input = Struct.new(:id, :created_at)

  # Record what the standard runner receives after native ordering has selected its turn.
  class CoreRunner
    attr_reader :events

    def initialize(run, inputs)
      @run = run
      @inputs = inputs
      @events = []
    end

    def perform(message, version) = perform_locked(message, version)

    private

    def perform_locked(message, version)
      @events << (message ? message.id : version)
      @run.wake_version += 1
    end
  end

  class OrderedRunner < CoreRunner
    prepend JrcFlows::BranefUraTurns
  end

  class AdmittedRunner < OrderedRunner
    private

    def authorized? = true
    def human_owned? = false

    def process_customer_turns(message)
      yield message
    end

    def pending_inputs
      inputs = @inputs
      relation = Object.new
      relation.define_singleton_method(:where) { |created_at:| inputs.select { |message| created_at.cover?(message.created_at) } }
      relation
    end
  end

  def setup
    @run = Run.new({ 'branef_ura_version' => 1, 'branef_first_input_id' => 'first' }, 'waiting', 3, Time.utc(2026, 12, 5, 13), 'first', 28)
  end

  def test_only_due_wake_of_the_waiting_first_menu_can_expire
    assert JrcFlows::BranefUraLifecycle.first_menu_due?(@run, 3, @run.wake_at)
    assert_equal false, JrcFlows::BranefUraLifecycle.first_menu_due?(@run, 2, @run.wake_at)
    assert_equal false, JrcFlows::BranefUraLifecycle.first_menu_due?(@run, 3, @run.wake_at - 1)
    @run.node_id = 'another'
    assert_equal false, JrcFlows::BranefUraLifecycle.first_menu_due?(@run, 3, @run.wake_at)
  end

  def test_menu_requires_a_provider_identifier_and_successful_native_dispatch
    menu = Menu.new(99, nil, { 'jrc_flow_run_id' => 7, 'jrc_flow_node_id' => 'first', 'jrc_flow_delivery' => 'queued' }, 'sent')
    assert_equal false, JrcFlows::BranefUraLifecycle.confirmed_menu?(menu, 7, 'first')
    menu.source_id = 'wamid.synthetic'
    menu.content_attributes['jrc_flow_delivery'] = 'channel_processed'
    assert JrcFlows::BranefUraLifecycle.confirmed_menu?(menu, 7, 'first')
    assert_equal false, JrcFlows::BranefUraLifecycle.confirmed_menu?(menu, 8, 'first')
    menu.status = 'failed'
    assert_equal false, JrcFlows::BranefUraLifecycle.confirmed_menu?(menu, 7, 'first')
  end

  def test_saved_response_at_typed_input_deadline_wins_over_late_wake
    @run.node_id = 'email'
    @run.wake_at = Time.current - 20
    before = Input.new(41, @run.wake_at)
    after = Input.new(43, @run.wake_at + 1)
    ordered = AdmittedRunner.new(@run, [before, after])
    ordered.perform(nil, 3)
    assert_equal [41], ordered.events
  end

  def test_only_late_input_keeps_the_typed_input_timeout_branch
    @run.node_id = 'email'
    @run.wake_at = Time.current - 20
    ordered = AdmittedRunner.new(@run, [Input.new(42, @run.wake_at + 1)])
    ordered.perform(nil, 3)
    assert_equal [3], ordered.events
  end
end
