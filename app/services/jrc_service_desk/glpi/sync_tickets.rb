# frozen_string_literal: true

class JrcServiceDesk::Glpi::SyncTickets
  def call(connection:, actor:, client: nil, run: nil)
    @connection = connection
    if run && (run.account_id != connection.account_id || run.glpi_connection_id != connection.id || run.account_user_id != actor.id)
      raise Pundit::NotAuthorizedError
    end
    @run = run
    return @run if @run && @run.reload.state != 'running'

    @identity = { account: connection.account, user: actor.user, account_user: actor }
    @access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
    raise Pundit::NotAuthorizedError unless @access.context.administrator? && @access.connection.id == connection.id

    @version = @run ? @run.connection_version : connection.lock_version
    @seen = {}
    @run ||= JrcServiceDesk::GlpiSyncRun.create!(account: connection.account, glpi_connection: connection,
      account_user: actor, connection_version: @version)
    current_access!
    if client
      collect(client)
    else
      JrcServiceDesk::Glpi::Client.new(connection).session { |remote| collect(remote) }
    end
    @run
  rescue JrcServiceDesk::Glpi::Error, Pundit::NotAuthorizedError => e
    raise unless @run

    @run.update!(state: 'failed', finished_at: Time.current,
                 coverage: @run.coverage.merge('phase' => 'failed', 'error' => e.respond_to?(:code) ? e.code : 'access_revoked'))
    @run
  end

  private

  def collect(client)
    coverage = {}
    @access.entity_ids.each do |entity|
      current_access!
      coverage[entity.to_s] = collect_entity(client, entity)
      @run.update!(coverage: coverage)
    end
    current_access!
    complete = coverage.values.all? { |entry| entry['state'] == 'complete' }
    if complete
      JrcServiceDesk::GlpiTicketSnapshot.where(account_id: @connection.account_id, glpi_connection_id: @connection.id)
        .where('glpi_sync_run_id IS DISTINCT FROM ?', @run.id).update_all(active: false)
    end
    @run.update!(state: complete ? 'complete' : 'partial', finished_at: Time.current)
  end

  def collect_entity(client, entity)
    observed = 0
    indexed = 0
    reused = 0
    actor_unavailable = 0
    failures = []
    query = JrcServiceDesk::Glpi::TicketQuery.new(@access, { 'entity_id' => entity })
    # Capture each entity's search pages before slow detail/actor requests.
    # The collection still rejects count changes and duplicate IDs.
    rows = client.collection('search/Ticket/', query.parameters(offset: 0, size: 200)).to_a
    rows.each do |row|
      access = current_access!
      id = JrcServiceDesk::Input.id(row.fetch('2'))
      raise JrcServiceDesk::Glpi::Error.new('source_changed', 409) if @seen[id]

      @seen[id] = true
      observed += 1
      begin
        item = JrcServiceDesk::Glpi::Normalize.search(row)
        snapshot = JrcServiceDesk::GlpiTicketSnapshot.find_or_initialize_by(account: @connection.account,
          glpi_connection: @connection, remote_id: id)
        if snapshot.persisted? && access.all_tickets? &&
           JrcServiceDesk::Glpi::ClosedTicketReuse.allowed?(snapshot, item, entity: entity, unit: access.unit_for(entity),
                                                          version: @version, now: Time.current)
          access.authorize_ticket!(client, snapshot.payload)
          snapshot.update!(glpi_sync_run: @run)
          reused += 1
          indexed += 1
          next
        end
        detail = client.get("Ticket/#{id}")
        actual_entity = JrcServiceDesk::Glpi::Identifiers.remote(detail.fetch('entities_id'))
        unless actual_entity == entity && JrcServiceDesk::Input.id(detail.fetch('id')) == id
          raise JrcServiceDesk::Glpi::Error.new('entity_mismatch', 409)
        end
        access.authorize_ticket!(client, detail)
        actors = JrcServiceDesk::Glpi::TicketActors.new.call(client: client, ticket_id: id)
        actor_unavailable += 1 unless actors.fetch('actor_scope_available')
        snapshot.update!(unit_id: access.unit_for(actual_entity), entity_id: actual_entity, connection_version: @version,
          payload: item.merge(JrcServiceDesk::Glpi::Normalize.detail(detail)).merge(actors),
          observed_at: Time.current, glpi_sync_run: @run, active: true)
        indexed += 1
      rescue JrcServiceDesk::Glpi::Error, Pundit::NotAuthorizedError, KeyError => e
        failures << (e.respond_to?(:code) ? e.code : e.is_a?(KeyError) ? 'invalid_response' : 'access_revoked')
      end
    end
    { 'state' => failures.empty? ? 'complete' : 'partial', 'observed' => observed, 'indexed' => indexed,
      'error' => failures.first, 'errors' => failures.tally, 'actor_unavailable' => actor_unavailable, 'reused_closed' => reused }
  rescue JrcServiceDesk::Glpi::Error, Pundit::NotAuthorizedError, KeyError => e
    { 'state' => 'partial', 'observed' => observed, 'indexed' => indexed,
      'error' => e.respond_to?(:code) ? e.code : e.is_a?(KeyError) ? 'invalid_response' : 'access_revoked' }
  end

  def current_access!
    raise JrcServiceDesk::Glpi::Error.new('sync_cancelled', 409) unless @run.reload.state == 'running'
    raise JrcServiceDesk::Glpi::Error.new('configuration_changed', 409) unless @connection.reload.lock_version == @version

    access = JrcServiceDesk::Glpi::Access.new(@identity).ready!
    raise Pundit::NotAuthorizedError unless access.context.administrator?

    access
  end
end
