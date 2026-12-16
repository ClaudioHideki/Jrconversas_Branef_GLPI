# frozen_string_literal: true

class JrcServiceDesk::Glpi::AutomationCommand
  class NewEscalation < JrcServiceDesk::Glpi::Execute
    private

    # Never move a ticket back to New after a technician has started work.
    def send_mutation(client, command, verb, payload)
      return super unless command.operation == 'ticket.branef_new'

      guard_new_status!(client, command)
      super
    end

    def guard_new_status!(client, command)
      id = command.target_id
      path = "Ticket/#{id}"
      group = ENV.fetch('BRANEF_GLPI_N3_GROUP_ID')
      assigned = client.collection("#{path}/Group_Ticket/").any? do |actor|
        actor['type'].to_s == '2' && actor['tickets_id'].to_s == id.to_s && actor['groups_id'].to_s == group
      end
      staffed = client.collection("#{path}/Ticket_User/").any? { |actor| actor['type'].to_s == '2' }
      untouched = %w[ITILFollowup ITILSolution TicketTask].all? { |type| client.collection("#{path}/#{type}/").empty? }
      row = client.get(path)
      key = command.idempotency_key.match(%r{\Abranef-resolution/(JRC-\d+-\d+)/plan/new\z})
      valid = key && assigned && !staffed && untouched && row['id'].to_s == id.to_s &&
              row['entities_id'].to_s == command.entity_id.to_s && row['name'].to_s.start_with?("[#{key[1]}] ") &&
              row['status'].to_s == '2' && row['users_id_lastupdater'].to_s == command.technical_user_id.to_s &&
              row['date_mod'].to_s == command.expected_version && row['is_deleted'].to_i.zero?
      raise JrcServiceDesk::Glpi::Error.new('n3_status_changed', 409) unless valid
    end

    # GLPI 10 computes ASSIGNED when the first responsible group arrives.
    # Keep this transport option internal to the validated new N3 request.
    def creation_payload(payload)
      payload.merge('_do_not_compute_status' => true)
    end

    def creation_policy(contract, template_version, planned_intake_status)
      raise ArgumentError unless contract.input['status'] == 1 && !planned_intake_status &&
                                 contract.input['_groups_id_assign'].to_s == ENV.fetch('BRANEF_GLPI_N3_GROUP_ID')

      super.merge('branef_new' => true)
    end
  end

  def initialize(authorizer: nil)
    @authorizer = authorizer
  end

  def create(user_context:, destination:, attributes:, idempotency_key:, template_version: nil, planned_intake_status: false, branef_new: false)
    binding = JrcServiceDesk::Glpi::Destination.new(destination)
    access = binding.access!(user_context)
    executor_class = branef_new ? NewEscalation : JrcServiceDesk::Glpi::Execute
    executor = executor_class.new(access_authorizer: lambda do |fresh|
      binding.access!(fresh.context.to_h)
      @authorizer&.call
    end)
    executor.call(access: access, operation: 'ticket.create', target_id: nil,
      entity_id: binding.values.fetch('entity_id'), attributes: attributes, idempotency_key: idempotency_key,
      template_version: template_version, planned_intake_status: planned_intake_status)
  end

  def call(user_context:, reference:, operation:, attributes:, idempotency_key:, expected_version: nil, reason: nil, target_id: nil, branef_plan: false)
    ref = JrcServiceDesk::Glpi::Reference.new(reference)
    access = JrcServiceDesk::Glpi::Access.new(user_context).ready!
    ref.authorize_local!(access: access, operational: true)
    descriptor = JrcServiceDesk::Glpi::OperationCatalogue.fetch(operation)
    values = ref.values
    raise ArgumentError if target_id && (descriptor[:verb] == 'post' || !descriptor[:parent])
    if descriptor[:parent]
      raise ArgumentError unless descriptor[:parent] == values['itemtype']
      raise ArgumentError if attributes.stringify_keys.key?('parent_id') && attributes.stringify_keys['parent_id'].to_s != values['remote_id'].to_s

      attributes = attributes.stringify_keys.merge('parent_id' => values['remote_id'])
      target = descriptor[:verb] == 'post' ? nil : JrcServiceDesk::Input.id(target_id)
    else
      raise ArgumentError unless descriptor[:verb] != 'post' && descriptor[:type] == values['itemtype']

      target = values['remote_id']
    end
    # Execute verifies the live target/parent after persisting intent, before any source write.
    executor_class = operation == 'ticket.branef_new' ? NewEscalation : JrcServiceDesk::Glpi::Execute
    executor = executor_class.new(access_authorizer: lambda do |fresh|
      ref.authorize_local!(access: fresh, operational: true)
      @authorizer&.call
    end)
    executor.call(access: access, operation: operation, target_id: target,
      entity_id: values['entity_id'], attributes: attributes, idempotency_key: idempotency_key,
      expected_version: expected_version, reason: reason, branef_plan: branef_plan)
  end
end
