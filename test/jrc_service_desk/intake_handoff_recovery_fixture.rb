# frozen_string_literal: true

module IntakeHandoffRecoveryFixture
  private

  def assert_single_planned_ticket
    assert_equal 1, (@remote.writes.count { |verb, type, *_| verb == :post && type == 'Ticket' })
    assert_equal 3, @remote.writes.first.last.fetch('status')
  end

  def rejected_handoff
    demand = reject_original_delivery
    prepare_recovery_source
    [demand.reload, eligible_operator]
  end

  def recover(demand, actor)
    JrcServiceDesk::Intake::Delivery.new.recover(demand: demand, operator_context: actor,
                                                 marker: 'Synthetic support request', expected_status: 3)
  end

  def enable_empty_remote_search
    @remote.define_singleton_method(:get) do |path, *args|
      return { 'totalcount' => 0, 'data' => [] } if path == 'search/Ticket/'

      super(path, *args)
    end
  end

  def assert_recovery_identity(demand, actor, original_source)
    demand.reload
    assert_equal original_source, demand.source_context
    assert_equal @member.id, demand.account_user_id
    assert_equal actor[:account_user].id, demand.delivery_receipts.fetch('recovery').fetch('account_user_id')
    command = JrcServiceDesk::GlpiCommand.find_by!(account: @account, idempotency_key: "intake/#{demand.episode_key}/ticket")
    assert_equal actor[:account_user].id, command.account_user_id
  end

  def reject_original_delivery
    mappings = @delivery_configuration.mappings.deep_dup
    mappings.fetch('routes').first.merge!('creation_attributes' => true, 'request_type_id' => 8)
    configuration = JrcServiceDesk::IntakeConfiguration.create!(
      account: @account, inbox: @inbox, created_by_account_user: @member, revision: 3, catalogue: @catalogue,
      mode: 'on_handoff', enabled: true, remote_writes_enabled: true, mappings: mappings
    )
    @effect['value_json'] = JSON.generate(@handoff.merge('configuration_id' => configuration.id, 'configuration_revision' => 3))
    receipt = @apply.call(@conversation.display_id, @effect)
    demand = JrcServiceDesk::IntakeDemand.find(receipt.domain_result.dig('intake', 'id'))
    membership = JrcServiceDesk::UnitMembership.find_by!(account: @account, unit: @unit, account_user: @member)
    membership.update!(active: false)
    result = JrcServiceDesk::Intake::Delivery.new.call(demand_id: demand.id)
    assert_equal 'intake_not_authorized', result.fetch(:error_code)
    demand
  end

  def eligible_operator
    user = User.new(name: 'Recovery operator', email: "#{SecureRandom.hex(8)}@example.invalid",
                    password: 'Synthetic-Lab-Only123!', provider: 'email')
    user.skip_confirmation!
    user.save!
    member = AccountUser.create!(account: @account, user: user, role: 'administrator')
    JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: member, active: true)
    { account: @account, user: user, account_user: member }
  end

  def prepare_recovery_source
    @remote.rows.fetch('ITILCategory/10')['tickettemplates_id_demand'] = 21
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'WhatsApp' }
    @remote.rows['getActiveEntities/'] = { 'active_entity' => { 'active_entities' => [{ 'id' => 0 }] } }
    @remote.rows['TicketTemplate/21'] = { 'id' => 21, 'entities_id' => 0, 'is_recursive' => 0, 'date_mod' => 'v1' }
    @remote.rows['TicketTemplate/21/TicketTemplatePredefinedField/'] = []
    @remote.define_singleton_method(:collection) do |path, *args|
      return rows.fetch(path) if path == 'TicketTemplate/21/TicketTemplatePredefinedField/'

      super(path, *args)
    end
  end
end
