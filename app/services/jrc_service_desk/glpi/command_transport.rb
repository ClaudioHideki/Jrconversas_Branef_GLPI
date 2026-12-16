# frozen_string_literal: true

module JrcServiceDesk::Glpi::CommandTransport
  private

  def authorize_internal_operation!(operation, branef_plan)
    raise Pundit::NotAuthorizedError if operation == 'ticket.plan' && !branef_plan
    return unless operation == 'ticket.branef_new'

    raise Pundit::NotAuthorizedError unless is_a?(JrcServiceDesk::Glpi::AutomationCommand::NewEscalation)
  end

  def send_mutation(client, command, verb, payload)
    case verb
    when 'post' then client.create_item(command.itemtype, creation_payload(payload))
    when 'patch' then client.update_item(command.itemtype, command.target_id, payload)
    when 'delete' then client.delete_item(command.itemtype, command.target_id)
    end
  end

  def creation_payload(payload)
    payload
  end
end
