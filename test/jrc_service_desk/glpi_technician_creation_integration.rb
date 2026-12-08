# frozen_string_literal: true

require_relative 'glpi_ticket_form_integration'

class GlpiTechnicianCreationSource < GlpiTicketFormSource
  attr_accessor :assignment_allowed, :omit_assignment

  def initialize
    super
    @assignment_allowed = true
  end

  def get(path, *)
    result = super
    result['active_profile']['ticket'] &= ~8192 if path == 'getActiveProfile/' && !assignment_allowed
    result
  end

  def collection(path, *)
    result = super
    if !omit_assignment && (match = path.match(%r{\ATicket/(\d+)/Ticket_User/\z}))
      technician = rows.fetch("Ticket/#{match[1]}")['_users_id_assign']
      result << { 'id' => 2, 'tickets_id' => match[1].to_i, 'users_id' => technician, 'type' => 2 } if technician
    end
    result
  end
end

class GlpiTechnicianCreationTest < GlpiIntegrationTest
  def setup
    super
    @connection.update!(primary_source: true, user_mappings: [{ 'account_user_id' => @member.id, 'glpi_user_id' => 77 }])
    @remote = GlpiTechnicianCreationSource.new
    @execute = JrcServiceDesk::Glpi::Execute.new(client_factory: ->(_) { @remote })
    @access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
    @attributes = { 'name' => '[JRC-1-101] Synthetic human service', 'content' => 'Synthetic public conversation',
      'type' => 1, 'urgency' => 3, 'impact' => 3, '_users_id_assign' => 77 }
  end

  def test_mapped_agent_creates_one_planned_ticket_and_can_read_the_assignment
    @member.update!(role: 'agent')
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: @member,
      active: true, availability: 'available')
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'WhatsApp' }
    @access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
    @attributes.merge!('status' => 3, 'requesttypes_id' => 8)
    receipt = create(planned_intake_status: true)
    assert_equal 'succeeded', receipt[:state], receipt.inspect
    assert_equal receipt[:id], create(planned_intake_status: true)[:id]
    assert_equal 1, @remote.writes.length
    assert_equal 3, @remote.rows['Ticket/501']['status']
    assert_equal 77, @remote.writes.last.last['_users_id_assign']
    @access.authorize_ticket!(@remote, @remote.rows['Ticket/501'])
  end

  def test_inactive_or_foreign_entity_technician_is_rejected_before_post
    @remote.rows['User/77']['is_active'] = 0
    assert_equal 'rejected', create(key: 'inactive')[:state]
    @remote.rows['User/77']['is_active'] = 1
    @remote.user_profiles[77].first['entities_id'] = 999
    assert_equal 'rejected', create(key: 'foreign')[:state]
    assert_empty @remote.writes
  end

  def test_recursive_technician_profile_can_apply_to_the_ticket_entity
    @remote.rows['Entity/8'] = { 'id' => 8, 'entities_id' => 0, 'tickettype' => -2,
      'tickettemplates_strategy' => -2, 'tickettemplates_id' => 0 }
    @remote.rows['TicketTemplate/10']['is_recursive'] = 1
    @remote.user_profiles[77].first['is_recursive'] = 1
    @connection.update!(entity_mappings: [{ 'entity_id' => 8, 'unit_id' => @unit.id }])
    @access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
    assert_equal 'succeeded', create(entity: 8)[:state]
    assert_equal 1, @remote.writes.length
  end

  def test_assignment_requires_both_local_and_source_permissions
    @remote.assignment_allowed = false
    assert_equal 'operation_not_permitted', create(key: 'source-denied')[:error_code]
    @remote.assignment_allowed = true
    original = JrcServiceDesk::OperationalContext.method(:new)
    factory = lambda do |identity|
      context = original.call(identity)
      permission = context.method(:capability?)
      context.define_singleton_method(:capability?) { |key| key == :tickets_assign ? false : permission.call(key) }
      context
    end
    receipt = JrcServiceDesk::OperationalContext.stub(:new, factory) { create(key: 'local-denied') }
    assert_equal 'not_authorized', receipt[:error_code]
    assert_empty @remote.writes
  end

  def test_template_assigned_technician_is_supported_and_hidden_value_cannot_be_overridden
    @remote.rules[10]['Predefined'] = [{ 'id' => 1, 'tickettemplates_id' => 10, 'num' => 5, 'value' => '77' }]
    @remote.rules[10]['Hidden'] = [{ 'id' => 2, 'tickettemplates_id' => 10, 'num' => 5 }]
    @attributes['_users_id_assign'] = 88
    assert_equal 'hidden_field_override', create(key: 'override')[:error_code]
    @attributes['_users_id_assign'] = 77
    assert_equal 'succeeded', create[:state]
    assert_equal 1, @remote.writes.length
  end

  def test_unconfirmed_assignment_is_not_success_and_replay_does_not_duplicate
    @remote.omit_assignment = true
    receipt = create
    assert_equal 'indeterminate', receipt[:state]
    assert_equal receipt[:id], create[:id]
    assert_equal 1, @remote.writes.length
  end

  def create(entity: 0, key: 'mapped-agent-create', **options)
    @execute.call(access: @access, operation: 'ticket.create', target_id: nil, entity_id: entity,
      attributes: @attributes, idempotency_key: key, **options)
  end
end
