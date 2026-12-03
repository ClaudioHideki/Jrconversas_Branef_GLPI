# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../app/services/jrc_service_desk/branef_resolution/workflow'

class BranefResolutionWorkflowTest < Minitest::Test
  class Source
    attr_reader :created, :updates, :histories, :solutions

    def initialize
      @created = {}
      @updates = {}
      @histories = {}
      @solutions = {}
    end

    def create(attributes, key)
      @created[key] ||= { 'id' => 42 }.merge(attributes)
    end

    def update(ticket, attributes, key)
      @updates[key] ||= ticket.merge(attributes)
    end

    def append(ticket, history, key)
      @histories[key] ||= [ticket['id'], history]
    end

    def solve(ticket, solution, key)
      @solutions[key] ||= [ticket['id'], solution]
    end
  end

  def setup
    @source = Source.new
    @workflow = JrcServiceDesk::BranefResolution::Workflow.new(@source)
    @attributes = { 'name' => '[JRC-1-20] Emissão de talonário', 'itilcategories_id' => 38 }
    @history = "Cliente: Preciso emitir um talonário.\nAtendente: A emissão foi corrigida."
  end

  def test_direct_agent_replays_the_same_creation_and_solution
    2.times do
      result = @workflow.call(protocol: 'JRC-1-20', ticket: nil, attributes: @attributes, history: @history, solution: 'Emissão corrigida')
      assert_equal 42, result['id']
    end
    assert_equal 1, @source.created.size
    assert_equal "#{@history}\n\nRegistro de encerramento do atendente: Emissão corrigida", @source.created.values.first['content']
    assert_equal 38, @source.created.values.first['itilcategories_id']
    assert_empty @source.solutions
    assert_empty @source.histories
  end

  def test_ura_reuses_the_ticket_and_appends_history_once
    2.times do
      result = @workflow.call(protocol: 'JRC-1-20', ticket: { 'id' => 19 }, attributes: @attributes, history: @history,
                              solution: 'Emissão corrigida')
      assert_equal 19, result['id']
    end
    assert_empty @source.created
    assert_equal [[19, "#{@history}\n\nRegistro de encerramento do atendente: Emissão corrigida"]], @source.histories.values
    assert_equal @attributes['name'], @source.updates.values.first['name']
    assert_empty @source.solutions
  end
end
