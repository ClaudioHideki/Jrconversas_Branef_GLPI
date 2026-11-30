# frozen_string_literal: true

require 'minitest/autorun'

module JrcServiceDesk; end
module JrcServiceDesk::Intake; end
module JrcServiceDesk::Glpi; end
require_relative '../../app/services/jrc_service_desk/glpi/error'
require_relative '../../app/services/jrc_service_desk/intake/handoff_recovery'

class IntakeHandoffRecoveryContractTest < Minitest::Test
  def setup
    demand = Struct.new(:normalized_input).new({ 'description' => 'Reference CONFIRM-TEST-123 for the simulation' })
    @recovery = JrcServiceDesk::Intake::HandoffRecovery.new(demand, {}, 'CONFIRM-TEST-123', 3)
    @responses = { 'getActiveProfile/' => { 'active_profile' => { 'ticket' => 1024 } },
                   'getActiveEntities/' => { 'active_entity' => { 'active_entities' => [{ 'id' => 14 }] } },
                   'listSearchOptions/Ticket/' => { '21' => { 'table' => 'glpi_tickets', 'field' => 'content' } } }
    @searches = []
    @pages = [{ 'totalcount' => 0 }, { 'totalcount' => 0, 'data' => [] }]
    responses = @responses
    searches = @searches
    pages = @pages
    @client = Object.new
    @client.define_singleton_method(:get) do |path, parameters = {}|
      next responses.fetch(path) unless path == 'search/Ticket/'

      searches << parameters
      pages.shift
    end
  end

  def test_proves_absence_in_both_collections_with_the_pinned_marker_and_entity
    @recovery.verify_source!(@client, 14)
    assert_equal [0, 1], (@searches.map { |query| query.fetch('is_deleted') })
    @searches.each do |query|
      assert_equal [14, 'CONFIRM-TEST-123'], (query.fetch('criteria').map { |criterion| criterion.fetch('value') })
    end
  end

  def test_partial_glpi_visibility_blocks_even_when_the_search_would_be_empty
    @responses['getActiveProfile/']['active_profile']['ticket'] = 1
    error = assert_raises(JrcServiceDesk::Glpi::Error) { @recovery.verify_source!(@client, 14) }
    assert_equal 'intake_recovery_scope_unverified', error.code
    assert_empty @searches
  end

  def test_out_of_scope_entity_blocks_before_any_ticket_search
    error = assert_raises(JrcServiceDesk::Glpi::Error) { @recovery.verify_source!(@client, 11) }
    assert_equal 'intake_recovery_scope_unverified', error.code
    assert_empty @searches
  end

  def test_active_or_deleted_match_and_unverifiable_results_never_admit_creation
    [{ 'totalcount' => 1 }, { 'totalcount' => 0, 'data' => [{ '2' => '7' }] }, {}, []].each do |page|
      @pages.replace([{ 'totalcount' => 0 }, page])
      assert_raises(JrcServiceDesk::Glpi::Error) { @recovery.verify_source!(@client, 14) }
    end
  end
end
