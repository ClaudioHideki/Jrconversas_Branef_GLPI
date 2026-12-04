# frozen_string_literal: true

require 'minitest/autorun'
require 'active_support'
require 'active_support/core_ext'
require 'json'

module JrcFlows; end
require_relative '../../app/services/jrc_flows/ownership_entrypoints'
require_relative '../../app/services/jrc_flows/branef_ura_lifecycle'
require_relative '../../app/services/jrc_flows/branef_ura_nodes'
require_relative '../../app/services/jrc_flows/branef_ura_turns'
require_relative '../../app/services/jrc_flows/evaluator'
require_relative '../../app/services/jrc_flows/definition'
require_relative '../../app/services/jrc_flows/runner'
require_relative '../../app/services/jrc_flows/simulator'

class BranefNativeNodesTest < Minitest::Test
  Flow = Struct.new(:settings, :graph, :kind, :account, :engine)
  SimRun = Struct.new(:settings, :graph, :flow, :conversation, :account, :variables, :node_id, :steps, :trace, :status,
                      :wake_at, :wake_version, :finished_at) do
    def update!(**changes) = changes.each { |name, value| self[name] = value }
    def save! = true
  end
  class NativeRunner < JrcFlows::Runner
    attr_reader :prompts
    def initialize(run)
      super
      @prompts = []
    end
    def start = execute
    def answer(text, at: Time.current)
      @run.variables['message'] = text
      return if consume_input(Struct.new(:created_at).new(at)) == :waiting

      execute
    end
    private
    def authorized_node = node
    def branef_prompt(text)
      @prompts << evaluator.render(text)
      nil
    end
    def wait!(seconds, status)
      @run.update!(status: status, wake_at: seconds.positive? ? seconds.seconds.from_now : nil)
    end
  end

  def node(id, type, data = {})
    { 'id' => id, 'type' => type, 'label' => id, 'data' => data, 'position' => { 'x' => 0, 'y' => 0 } }
  end

  def edge(from, port, to)
    { 'id' => "#{from}-#{port}", 'source' => from, 'target' => to, 'port' => port }
  end

  def setup
    @menu = { 'text' => 'Escolha', 'variable' => 'choice', 'attempts' => 2, 'error' => 'Inválido',
              'options' => [{ value: '1', label: 'Ajuda' }].to_json, 'timeout' => 600 }
    @input = { 'text' => 'Informe seu e-mail', 'variable' => 'email', 'format' => 'email', 'attempts' => 2,
               'error' => 'Confira o e-mail', 'timeout' => 900 }
    nodes = [node('s', 'start'), node('m', 'branef_menu', @menu), node('m2', 'branef_menu', @menu.merge('timeout' => 0, 'variable' => 'second')),
             node('i', 'branef_input', @input), node('done', 'end'), node('bad', 'end')]
    edges = [edge('s', 'next', 'm'), edge('m', 'option-1', 'm2'), edge('m', 'exhausted', 'bad'), edge('m2', 'option-1', 'i'),
             edge('m2', 'exhausted', 'bad'), edge('i', 'next', 'done'), edge('i', 'timeout', 'bad'), edge('i', 'exhausted', 'bad')]
    settings = { 'branef_ura_version' => 1, 'branef_first_input_id' => 'm', 'inbox_ids' => [3], 'days' => [], 'trigger' => 'message_created' }
    @flow = Flow.new(settings, { 'nodes' => nodes, 'edges' => edges }, 'chatbot', Struct.new(:inboxes).new(Struct.new(:ids).new([3])), 'native')
    @run = SimRun.new(settings.deep_dup, @flow.graph, @flow, nil, nil, {}, 'm', 0, [], 'running', nil, 0)
    @runner = NativeRunner.new(@run)
  end

  def test_profile_graph_allows_only_waiting_cycles_and_valid_ports
    definition = JrcFlows::Definition.new(@flow)
    assert_empty definition.errors
    @flow.graph['edges'].find { |e| e['source'] == 'm2' && e['port'] == 'exhausted' }['target'] = 'm'
    assert_empty definition.errors
    @flow.settings.delete('branef_ura_version')
    refute_empty definition.errors
    @flow.settings['branef_ura_version'] = 1
    @flow.graph['nodes'] << node('loop', 'branef_continue')
    @flow.graph['edges'] << edge('loop', 'next', 'loop')
    @flow.graph['edges'].find { |e| e['source'] == 'm2' && e['port'] == 'exhausted' }['target'] = 'loop'
    assert definition.errors.any? { |error| error.match?(/ciclo/) }
  end

  def test_menu_history_retries_and_input_validation
    @runner.start
    assert_includes @runner.prompts.last, '1 - Ajuda'
    @runner.answer('1')
    assert_equal 'm2', @run.node_id
    assert_nil @run.wake_at
    @runner.answer(' VOLTAR ')
    assert_equal 'm', @run.node_id
    refute @run.variables.key?('choice')
    @runner.answer('0')
    assert_equal 'm', @run.node_id
    @runner.answer('1')
    @runner.answer('9')
    assert_includes @runner.prompts.last, 'Inválido'
    @runner.answer('1')
    deadline = @run.wake_at
    @runner.answer('invalid')
    assert_equal deadline, @run.wake_at
    assert_equal 'Confira o e-mail', @runner.prompts.last
    @runner.answer(' fixture@example.invalid ')
    assert_equal 'fixture@example.invalid', @run.variables['email']
    assert_equal 'done', @run.trace.last[:node_id]
  end

  def test_exhaustion_and_late_input_do_not_store_invalid_data
    @runner.start
    2.times { @runner.answer('9') }
    assert_equal 'bad', @run.trace.last[:node_id]
    @run.node_id = 'i'
    @runner.start
    @runner.answer('fixture@example.invalid', at: @run.wake_at + 1)
    refute @run.variables.key?('email')
    assert_equal 'bad', @run.trace.last[:node_id]
  end

  def test_cpf_cnpj_check_digits_and_format
    parser = JrcFlows::BranefUraNodes
    assert_equal '52998224725', parser.capture('cpf', '529.982.247-25')
    assert_nil parser.capture('cpf', '529.982.247-26')
    assert_nil parser.capture('cpf', '00000000000')
    assert_equal '11222333000181', parser.capture('cnpj', '11.222.333/0001-81')
    assert_nil parser.capture('cnpj', '11.222.333/0001-82')
    assert_equal ' local ', parser.capture('text', ' local ')
  end

  def test_field_routes_missing_and_preserves_previous_target
    data = { 'source' => 'obj', 'target' => 'destination', 'field' => 'a.b', 'error_variable' => 'field_error' }
    @flow.graph['nodes'] << node('field', 'branef_field', data)
    @flow.graph['edges'].concat([edge('field', 'success', 'done'), edge('field', 'error', 'bad')])
    @run.node_id = 'field'
    @run.variables['obj'] = '{"a":{"b":false}}'
    @runner.start
    assert_equal false, @run.variables.fetch('destination')
    assert_equal 'done', @run.trace.last[:node_id]
    @run.node_id = 'field'
    @run.variables['obj'] = {}
    @runner.start
    assert_equal 'bad', @run.trace.last[:node_id]
    assert_equal false, @run.variables.fetch('destination')
    assert_equal({ 'code' => 'AUTOMATION_DATA_FIELD_MISSING' }, @run.variables.fetch('field_error'))
  end

  def test_branef_variable_can_explicitly_clear_a_previous_selection
    @flow.graph['nodes'] << node('clear', 'variable', { 'variable' => 'choice', 'value' => '' })
    @flow.graph['edges'].find { |e| e['source'] == 's' }['target'] = 'clear'
    @flow.graph['edges'] << edge('clear', 'next', 'm')
    assert_empty JrcFlows::Definition.new(@flow).errors
    @flow.graph['nodes'].last.fetch('data').delete('value')
    refute_empty JrcFlows::Definition.new(@flow).errors
  end

  def test_schedule_is_local_and_end_exclusive
    data = { 'timezone' => 'America/Sao_Paulo', 'weekly' => [{ day: 1, start: '09:00', end: '17:00' }].to_json }
    assert JrcFlows::BranefUraNodes.open?(data, Time.utc(2026, 12, 7, 12))
    refute JrcFlows::BranefUraNodes.open?(data, Time.utc(2026, 12, 7, 20))
    refute JrcFlows::BranefUraNodes.open?(data, Time.utc(2026, 12, 6, 12))
  end

  def test_preview_displays_first_prompt_and_describes_the_simulation_boundary
    @menu['greeting'] = 'Olá! Protocolo {{branef_protocol}}'
    result = JrcFlows::Simulator.new(@flow, ['1']).perform
    assert_equal 'waiting', result.fetch(:status)
    item = result.fetch(:trace).last
    assert item.fetch(:waiting)
    assert_equal 'm', item.fetch(:node_id)
    assert_includes item.fetch(:content), '1 - Ajuda'
    assert_includes item.fetch(:content), 'Protocolo JRC-SIMULACAO'
    assert_includes item.fetch(:content), 'prévia termina'
  end

  def test_greeting_and_protocol_share_one_prompt_only_on_first_visit
    @menu['greeting'] = 'Olá! Protocolo {{branef_protocol}}'
    @run.variables['branef_protocol'] = 'JRC-SYNTHETIC'
    @runner.start
    assert_equal 1, @runner.prompts.size
    assert_match(/Protocolo JRC-SYNTHETIC\n\nEscolha/, @runner.prompts.sole)
    @runner.answer('invalid')
    @runner.answer('1')
    @runner.answer('0')
    assert_equal 'm', @run.node_id
    assert_equal 1, @runner.prompts.count { |prompt| prompt.include?('Olá!') }
    assert_equal 4, @runner.prompts.size
  end

  def test_profile_graph_size_is_bounded_independently_of_standard_flows
    graph = @flow.graph
    graph['edges'].find { |e| e['source'] == 's' }['target'] = 'c0'
    155.times do |index|
      graph['nodes'] << node("c#{index}", 'branef_continue')
      graph['edges'] << edge("c#{index}", 'next', index == 154 ? 'm' : "c#{index + 1}")
    end
    assert_empty JrcFlows::Definition.new(@flow).errors
    @flow.settings.delete('branef_ura_version')
    assert_match(/150/, JrcFlows::Definition.new(@flow).errors.sole)
    @flow.settings['branef_ura_version'] = 1
    graph['nodes'].concat(Array.new(2049 - graph['nodes'].size) { node('extra', 'end') })
    assert_match(/2048/, JrcFlows::Definition.new(@flow).errors.sole)
  end
end
