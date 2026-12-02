# frozen_string_literal: true

require_relative 'glpi_test_helper'
require 'minitest/mock'

class GlpiQueueReaderIntegrationTest < GlpiIntegrationTest
  class Source
    attr_reader :criteria

    def session
      yield self
    end

    def get(path, parameters = {})
      case path
      when 'getMyEntities/'
        { 'myentities' => [{ 'id' => 9, 'name' => 'SISVISA' }, { 'id' => 10, 'name' => 'SIVISA+' }, { 'id' => 15, 'name' => 'Bahia' }] }
      when 'listSearchOptions/Ticket/'
        { '8' => { 'table' => 'glpi_groups', 'field' => 'completename' }, '80' => { 'table' => 'glpi_entities' } }
      when 'search/Ticket/'
        @criteria = parameters.fetch('criteria')
        { 'totalcount' => 2, 'data' => [{ '2' => 101, '1' => 'SISVISA N3' }, { '2' => 102, '1' => 'SIVISA+ N3' }] }
      when %r{\ATicket/(10[1-6])\z}
        id = path.split('/').last.to_i
        { 'id' => id, 'entities_id' => (id == 103 ? 15 : id.even? ? 10 : 9), 'status' => 1, 'priority' => 3,
          'name' => 'Lab queue ticket', 'content' => 'Lab description', 'is_deleted' => id == 106 ? 1 : 0 }
      else
        raise "Unexpected GLPI read: #{path}"
      end
    end

    def collection(path)
      _, item, relation = path.split('/')
      id = item.to_i
      case relation
      when 'Group_Ticket'
        [{ 'id' => 1, 'tickets_id' => id, 'groups_id' => id == 104 ? 1 : 3, 'type' => id == 105 ? 3 : 2 }]
      when 'ITILFollowup'
        [{ 'id' => 1, 'items_id' => id, 'itemtype' => 'Ticket', 'content' => 'Public', 'is_private' => 0 },
         { 'id' => 2, 'items_id' => id, 'itemtype' => 'Ticket', 'content' => 'Private', 'is_private' => 1 }]
      else
        []
      end
    end
  end

  def setup
    super
    role = @account.custom_roles.create!(name: 'GLPI queue reader', permissions: %w[jrc_service_desk_module_view jrc_service_desk_glpi_queue_read])
    @member.update!(role: :agent, custom_role: role)
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: @member, active: true)
    grant = { 'connection_id' => @connection.id, 'entity_ids' => [9, 10], 'group_id' => 3 }
    @account.update!(custom_attributes: { 'glpi_queue_readers' => { @member.id.to_s => grant } })
    @connection.update!(primary_source: true, entity_mappings: [9, 10, 15].map { |id| { entity_id: id, unit_id: @unit.id } },
                        user_mappings: [{ account_user_id: @member.id, glpi_user_id: 77 }])
    @source = Source.new
    @http = ActionDispatch::Integration::Session.new(Rails.application)
    @path = "/api/v1/accounts/#{@account.id}/jrc_service_desk/glpi"
    @headers = @user.create_new_auth_token.merge('X-JRC-GLPI-Connection-Id' => @connection.id.to_s,
                                                'X-JRC-GLPI-Connection-Version' => @connection.lock_version.to_s)
  end

  def test_live_list_limits_entity_and_assigned_group_with_primary_projection_on
    JrcServiceDesk::Glpi::Client.stub(:new, @source) do
      assert_equal [9, 10], fetch('context').fetch('entities').pluck('id')
      assert_empty fetch('capabilities').fetch('operations')
      result = fetch('tickets')
      assert_equal [101, 102], result.fetch('items').pluck('id')
      assert_equal 2, result.dig('meta', 'total')
      assert_equal [9, 10], @source.criteria.first.fetch('criteria').pluck('value')
      assert_includes @source.criteria, { 'field' => 8, 'searchtype' => 'equals', 'value' => 3, 'link' => 'AND' }
      assert_empty @source.criteria.select { |clause| [4, 5].include?(clause['field']) }
      @http.get("#{@path}/tickets", params: { entity_id: 15 }, headers: @headers)
      assert_equal 403, @http.response.status
    end
  end

  def test_direct_ticket_checks_current_group_assignment_and_exact_entity
    JrcServiceDesk::Glpi::Client.stub(:new, @source) do
      [101, 102].each do |id|
        result = fetch("tickets/#{id}")
        assert_equal id, result.dig('ticket', 'id')
        assert_equal ['Public'], result.dig('history', 'ITILFollowup', 'items').pluck('content')
      end
      assert_equal ['Public'], fetch('tickets/101/relations/followups').fetch('items').pluck('content')
      [103, 104, 105, 106].each do |id|
        @http.get("#{@path}/tickets/#{id}", headers: @headers)
        assert_equal 403, @http.response.status, "Ticket #{id} must be excluded"
      end
      @http.get("#{@path}/tickets/103/relations/followups", headers: @headers)
      assert_equal 403, @http.response.status
    end
  end

  def test_missing_grant_and_glpi_mutations_are_denied
    assert_raises(Pundit::NotAuthorizedError) { JrcServiceDesk::Glpi::Access.new(@identity) }
    JrcServiceDesk::Glpi::Client.stub(:new, ->(*) { flunk 'The GLPI client must not be opened' }) do
      @http.post("#{@path}/tickets", headers: @headers, params: {}, as: :json)
      assert_equal 403, @http.response.status
      @http.get("#{@path}/reports", headers: @headers)
      assert_equal 403, @http.response.status
      @account.update!(custom_attributes: {})
      @http.get("#{@path}/tickets", headers: @headers)
      assert_equal 403, @http.response.status
      @http.get("#{@path}/tickets/101", headers: @headers)
      assert_equal 403, @http.response.status
    end
  end

  private

  def fetch(path)
    @http.get("#{@path}/#{path}", headers: @headers)
    assert_equal 200, @http.response.status, @http.response.body
    JSON.parse(@http.response.body)
  end
end
