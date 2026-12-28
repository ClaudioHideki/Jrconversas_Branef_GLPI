# frozen_string_literal: true

# BRANEF's creation rule can replace the requested BOT group with N1/N2.
# Move only this specific, untouched assignment. Never move a person, an
# observer, a manually assigned group or a ticket already being worked on.
class JrcServiceDesk::Intake::UraBotTransfer
  DEFAULT_GROUP = 1

  def self.for_creation(demand, ticket, bot_group)
    raise JrcServiceDesk::Glpi::Error, 'ura_bot_assignment_unconfirmed' unless bot_group

    creation = JrcServiceDesk::GlpiCommand.find_by!(
      id: ticket.fetch(:id), account_id: demand.account_id, account_user_id: demand.account_user_id,
      idempotency_key: "intake/#{demand.episode_key}/ticket", state: 'succeeded', remote_id: demand.remote_id
    )
    new(creation, bot_group.id)
  end

  def initialize(creation, bot_id)
    @creation = creation
    @ticket_id = creation.remote_id
    @bot = JrcServiceDesk::Intake::UraBotGroup.new(bot_id)
    @path = "Ticket/#{@ticket_id}"
  end

  def initial_link(client, row)
    return unless row['date_mod'].present? && row['date_mod'] == row['date_creation']
    return unless original?(row) && untouched?(client)

    rows = assigned(client)
    return unless rows.one? && default?(rows.first)

    destinations!(client)
    { 'link_id' => JrcServiceDesk::Input.id(rows.first.fetch('id')), 'bot_id' => @bot.id, 'version' => row['date_mod'] }
  end

  def call(executor, reference, &authorize)
    @executor = executor
    @reference = reference
    @authorize = authorize
    @proof = @creation.result.fetch('ura_default_assignment')
    @link_id = @proof.fetch('link_id')
    reject! unless @proof.fetch('bot_id') == @bot.id && reference.values.fetch('remote_id').to_s == @ticket_id.to_s

    # The second command removes only the original relationship, after a
    # separate, durable and verified BOT assignment. Never retry unknown writes.
    state = ensure_bot_assignment
    return if state == :done

    reject! unless state == :both
    command!('group.delete', attributes: {}, target_id: @link_id, reason: 'Transferência da atribuição automática N1/N2 para BOT')
    reject! unless inspect_assignment == :done
  end

  private

  def ensure_bot_assignment
    state = inspect_assignment
    return state unless state == :original

    command!('group.create', attributes: { 'groups_id' => @bot.id, 'type' => 2 }, expected_version: @proof.fetch('version'))
    inspect_assignment
  end

  def inspect_assignment
    access = @authorize.call
    JrcServiceDesk::Glpi::Client.new(access.connection).session do |client|
      row = @reference.authorize!(access: access, client: client, operational: true)
      reject! unless original?(row) && untouched?(client)
      destinations!(client)
      identify(assigned(client), row)
    end
  end

  def identify(rows, ticket)
    bot = rows.select { |r| r['groups_id'].to_s == @bot.id.to_s }
    return :done if rows.one? && bot.one?

    reject! unless original_link?(rows)
    return :original if unchanged_assignment?(rows, ticket)
    return :both if dual_assignment?(rows, bot)

    reject!
  end

  def original_link?(rows)
    rows.one? { |r| default?(r) && r['id'].to_s == @link_id.to_s }
  end

  def unchanged_assignment?(rows, ticket)
    rows.one? && ticket['date_mod'] == @proof.fetch('version')
  end

  def dual_assignment?(rows, bot)
    rows.size == 2 && bot.one? && verified_bot_link?(bot.first)
  end

  def verified_bot_link?(link)
    JrcServiceDesk::GlpiCommand.exists?(
      account_id: @creation.account_id, glpi_connection_id: @creation.glpi_connection_id,
      account_user_id: @creation.account_user_id, operation: 'group.create', state: 'succeeded',
      parent_id: @ticket_id, remote_id: link.fetch('id'), idempotency_key: key('group.create')
    )
  end

  def command!(operation, **args)
    result = @executor.call(user_context: @authorize.call.context.to_h, reference: @reference.values,
                            operation: operation, idempotency_key: key(operation), **args)
    reject! unless result[:state] == 'succeeded'
  end

  def key(operation) = "#{@creation.idempotency_key}/bot/#{operation}"

  def original?(row)
    row['id'].to_s == @ticket_id.to_s && row['entities_id'].to_s == @creation.entity_id.to_s &&
      row['status'].to_s == '2' && row['is_deleted'].to_i.zero? && matches_creation?(row)
  end

  def matches_creation?(row)
    @creation.technical_user_id.present? && row['users_id_lastupdater'].to_s == @creation.technical_user_id.to_s &&
      row['name'] == @creation.request_payload['name'] &&
      JrcServiceDesk::Glpi::Normalize.text(row['content']).include?(@creation.correlation_marker)
  end

  def untouched?(client)
    %w[Ticket_User Supplier_Ticket].none? do |type|
      client.collection("#{@path}/#{type}/").any? { |actor| actor['type'].to_s == '2' }
    end && %w[ITILFollowup ITILSolution TicketTask].all? { |type| client.collection("#{@path}/#{type}/").none? }
  end

  def assigned(client)
    rows = client.collection("#{@path}/Group_Ticket/").to_a
    reject! unless rows.all? { |r| r['tickets_id'].to_s == @ticket_id.to_s }
    rows.select { |r| r['type'].to_s == '2' }
  end

  def default?(row) = row['groups_id'].to_s == DEFAULT_GROUP.to_s

  def destinations!(client)
    @bot.verify_destination!(client, @creation.entity_id)
    fallback = client.get("Group/#{DEFAULT_GROUP}")
    reject! unless fallback['id'].to_s == DEFAULT_GROUP.to_s && fallback['name'].to_s.strip == 'Suporte N1/N2' &&
                   JrcServiceDesk::Intake::UraBotGroup.applies?(client, fallback, @creation.entity_id) && @bot.id != DEFAULT_GROUP
  end

  def reject! = raise(JrcServiceDesk::Glpi::Error.new('ura_bot_assignment_unconfirmed', 409))
end
