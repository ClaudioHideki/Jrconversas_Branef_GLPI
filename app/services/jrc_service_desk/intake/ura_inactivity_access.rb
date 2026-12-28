# frozen_string_literal: true

class JrcServiceDesk::Intake::UraInactivityAccess
  def initialize(demand, destination)
    @demand = demand
    @destination = destination
  end

  def authorize!
    conversation = @demand.conversation.reload
    raise Pundit::NotAuthorizedError unless JrcServiceDesk::Intake::UraInactivity.enabled?(@demand.intake_configuration.reload, conversation)

    access = JrcServiceDesk::Glpi::Destination.new(@destination).access!(identity(conversation))
    raise Pundit::NotAuthorizedError unless access.context.capability?(:conversations_link)

    access
  end

  private

  def identity(conversation)
    # Only a previously sealed episode can finish independently. Origin still
    # checks credentials, scope, routing, membership and connection version.
    source = @demand.source_context
    active = JrcServiceDesk::Intake::UraInactivity.waiting_for_customer?(conversation) &&
             conversation.jrc_effect_control_revision == source.fetch('control_revision')
    return sealed_identity unless active
    return JrcServiceDesk::Intake::NativeMenuOrigin.new(@demand).authorize! if source.key?('native_run_id')
    return sealed_identity unless conversation.messages.incoming.maximum(:id) == source.fetch('last_incoming_id')

    JrcServiceDesk::Intake::Origin.new(@demand).authorize!
  end

  def sealed_identity
    raise Pundit::NotAuthorizedError unless JrcServiceDesk::Intake::UraCycleBoundary.sealed(@demand)

    JrcServiceDesk::Intake::Origin.new(@demand).authorize!(conversation_control: false)
  end
end
