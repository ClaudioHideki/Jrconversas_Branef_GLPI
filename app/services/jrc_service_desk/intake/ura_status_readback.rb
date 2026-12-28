# frozen_string_literal: true

# GLPI can promote a new ticket after assigning a group. This recognizes only the
# scoped robot creation, with the original principal and a verified source actor.
class JrcServiceDesk::Intake::UraStatusReadback
  attr_reader :transition, :default_assignment

  def initialize(access:, client:, command:)
    @access = access
    @client = client
    @command = command
  end

  def match?(field, expected, row)
    return deferred_bot_assignment?(expected, row) if field == '_groups_id_assign'

    return false unless field == 'status' && expected.to_s == '1' && row['status'].to_s == '2'
    return false unless eligible?(row)

    groups = assigned_groups(row)
    return false if groups.empty?

    @transition = { 'requested_status' => 1, 'applied_status' => 2, 'assigned_group_ids' => groups }
    true
  end

  private

  # Record an intermediate assignment, never a successful BOT transfer. The
  # delivery must create the BOT link and verify exclusive ownership separately.
  def deferred_bot_assignment?(expected, row)
    return false unless expected.to_s == ENV['BRANEF_GLPI_BOT_GROUP_ID'] && expected.to_i.positive?
    return false unless row['status'].to_s == '2' && eligible?(row) && assigned_groups(row) == [1]

    transfer = JrcServiceDesk::Intake::UraBotTransfer.new(@command, expected.to_i)
    @default_assignment = transfer.initial_link(@client, row)
    @default_assignment.present?
  end

  def eligible?(row)
    return false unless candidate? && correlated?(row)

    @demand = command_demand
    return false unless selected_demand?

    authorized_origin?
  end

  def candidate?
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] == @command.account_id.to_s && @access.connection.primary_source? &&
      @command.operation == 'ticket.create' && @command.account_user_id == @access.context.account_user.id
  end

  def correlated?(row)
    @command.remote_id.to_s == row['id'].to_s &&
      JrcServiceDesk::Glpi::Normalize.text(row['content']).include?(@command.correlation_marker)
  end

  def command_demand
    match = %r{\Aintake/([^/]+)/ticket\z}.match(@command.idempotency_key)
    return unless match && JrcFlowEffects::Request::UUID.match?(match[1])

    JrcServiceDesk::IntakeDemand.find_by(account_id: @command.account_id, episode_key: match[1])
  end

  def selected_demand?
    return false unless @demand && @demand.source_context['ura_inactivity'] == true && @demand.account_user_id == @command.account_user_id
    return false unless %w[sending indeterminate].include?(@demand.state)

    configuration = @demand.intake_configuration
    selected = JrcServiceDesk::Intake::UraInactivityScope.configuration_id(@demand.conversation)
    configuration.id.to_s == selected &&
      JrcServiceDesk::Intake::UraSelection.destination(@demand).fetch('entity_id').to_s == @command.entity_id.to_s
  end

  def authorized_origin?
    destination = @demand.source_context.slice('connection_id', 'connection_version').merge('entity_id' => @command.entity_id)
    fresh = JrcServiceDesk::Intake::UraInactivityAccess.new(@demand, destination).authorize!
    fresh.context.account_user.id == @command.account_user_id && fresh.connection.id == @command.glpi_connection_id
  end

  def assigned_groups(row)
    id = row.fetch('id')
    links = @client.collection("Ticket/#{id}/Group_Ticket/").to_a
    return [] unless links.all? { |link| link['tickets_id'].to_s == id.to_s }

    ids = links.filter_map { |link| JrcServiceDesk::Input.id(link['groups_id']) if link['type'].to_i == 2 && link['groups_id'].to_i.positive? }
    scope = JrcServiceDesk::Glpi::MetadataScope.new(access: @access, client: @client, entity_id: @command.entity_id)
    ids.uniq.sort.each { |group_id| authorize_group!(scope, group_id) }
  end

  def authorize_group!(scope, id)
    group = @client.get("Group/#{id}")
    raise JrcServiceDesk::Glpi::Error, 'invalid_response' unless group['id'].to_s == id.to_s
    raise Pundit::NotAuthorizedError unless [1, '1', true].include?(group['is_assign'])

    scope.authorize!('Group', group)
  end
end
