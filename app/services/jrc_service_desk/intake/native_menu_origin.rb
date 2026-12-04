# frozen_string_literal: true

# The published flow's administrator is the native actor. Recheck the flow, episode and menu at each GLPI operation.
class JrcServiceDesk::Intake::NativeMenuOrigin
  def self.capture(run)
    connection = JrcServiceDesk::GlpiConnection.find_by(account_id: run.account_id, enabled: true, primary_source: true)
    return unless connection

    { 'native_run_id' => run.id, 'flow_version' => run.settings.fetch('_flow_version'), 'actor_id' => run.flow.created_by_id,
      'connection_id' => connection.id, 'connection_version' => connection.lock_version }
  end

  def initialize(demand)
    @demand = demand
    @source = demand.source_context
  end

  def authorize!
    JrcFlows::OwnershipGuard.checkpoint!
    @run = JrcFlowRun.find_by!(id: @source.fetch('native_run_id'), account_id: @demand.account_id, conversation_id: @demand.conversation_id)
    raise Pundit::NotAuthorizedError unless flow_current? && menu_current?

    member = @demand.account.account_users.find_by!(id: @demand.account_user_id, user_id: @source.fetch('actor_id'), role: 'administrator')
    context = JrcServiceDesk::OperationalContext.new(account: @demand.account, account_user: member, user: member.user)
    raise Pundit::NotAuthorizedError unless context.native_operator? && context.capability?(:tickets_create)

    context.to_h
  end

  private

  def flow_current?
    @run.status == 'waiting' && publication_current? &&
      JrcFlows::BranefUraLifecycle.profile?(@run.settings) && JrcFlows::BranefUraLifecycle.current?(@run) &&
      JrcFlows::BranefUraLifecycle.first_input?(@run) && @run.event_key == "branef-entry:#{@source.fetch('last_incoming_id')}"
  end

  def publication_current?
    flow = @run.flow
    JrcFlows::Access.enabled?(@run.account) && flow.connection_id.nil? && flow.status == 'active' &&
      flow.created_by_id == @source.fetch('actor_id') && flow.lock_version == @source.fetch('flow_version')
  end

  def menu_current?
    conversation = @run.conversation
    attendance = conversation.branef_attendances.open.find(@source.fetch('attendance_id'))
    return false unless attendance.protocol == @source.fetch('branef_protocol')

    wait = attendance.resolution.fetch(JrcFlows::BranefMenuDeadline::KEY)
    return false unless wait.values_at('state', 'demand_id', 'episode_key', 'run_id') == ['admitted', @demand.id, @demand.episode_key, @run.id]
    return false if conversation.assignee_agent_bot_id
    return false if JrcServiceDesk::Intake::NativeEntryProtocol.inputs_after(conversation, attendance.first_message_id).exists?

    delivered_menu?(conversation, wait.fetch('menu_id'))
  end

  def delivered_menu?(conversation, menu_id)
    menu = conversation.messages.outgoing.where(private: false).find(menu_id)
    JrcFlows::BranefUraLifecycle.confirmed_menu?(menu, @run.id, @run.node_id)
  end
end
