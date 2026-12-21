# frozen_string_literal: true

require_relative 'glpi_test_helper'

class GlpiProjectionTest < GlpiIntegrationTest
  def test_unchanged_closed_ticket_reuses_verified_details_but_not_a_new_observation_time
    stamp = '2026-12-20 14:02:31'
    row = { '2' => 101, '1' => 'Synthetic', '12' => 6, '19' => stamp, '8' => 'N3' }
    detail = { 'id' => 101, 'entities_id' => 0, 'name' => 'Synthetic', 'status' => 6, 'date_mod' => stamp }
    first = Minitest::Mock.new
    first.expect(:collection, [row], ['search/Ticket/', Hash])
    first.expect(:get, detail, ['Ticket/101'])
    first.expect(:collection, [], ['Ticket/101/Ticket_User/'])
    sync = ->(client) { JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: client) }
    assert_equal 'complete', sync.call(first).state
    first.verify
    snapshot = JrcServiceDesk::GlpiTicketSnapshot.find_by!(glpi_connection: @connection, remote_id: 101)
    observed_at = snapshot.observed_at
    unchanged = Minitest::Mock.new
    unchanged.expect(:collection, [row], ['search/Ticket/', Hash])
    second = sync.call(unchanged)
    assert_equal 1, second.coverage.fetch('0').fetch('reused_closed')
    assert_equal second.id, snapshot.reload.glpi_sync_run_id
    assert_equal observed_at, snapshot.observed_at
    unchanged.verify
    changed = Minitest::Mock.new
    changed.expect(:collection, [row.merge('12' => 2)], ['search/Ticket/', Hash])
    changed.expect(:get, detail.merge('status' => 2), ['Ticket/101'])
    changed.expect(:collection, [], ['Ticket/101/Ticket_User/'])
    assert_equal 0, sync.call(changed).coverage.fetch('0').fetch('reused_closed')
    assert_equal 2, snapshot.reload.payload.fetch('status')
    changed.verify
  end

  def test_native_default_and_account_selected_source
    assert_equal 'native', JrcServiceDesk::Glpi::PrimarySource.for(@identity)
    @connection.update!(primary_source: true)
    assert_equal 'glpi', JrcServiceDesk::Glpi::PrimarySource.for(@identity)
    @connection.update!(enabled: false)
    assert_equal 'glpi', JrcServiceDesk::Glpi::PrimarySource.for(@identity)
  end

  def test_root_without_label_is_indexed_by_verified_entity_id
    client = Minitest::Mock.new
    client.expect(:collection, [{ '2' => 101, '1' => 'Root ticket' }], ['search/Ticket/', Hash])
    client.expect(:get, { 'id' => 101, 'entities_id' => 0, 'name' => 'Root ticket' }, ['Ticket/101'])
    client.expect(:collection, [], ['Ticket/101/Ticket_User/'])
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: client)
    assert_equal 'complete', run.state
    row = JrcServiceDesk::GlpiTicketSnapshot.find_by!(glpi_connection: @connection, remote_id: 101)
    assert_equal 0, row.entity_id
    assert_equal @unit.id, row.unit_id
    assert_equal @connection.lock_version, row.connection_version
    client.verify
  end

  def test_detail_mismatch_is_partial_and_never_invents_a_unit
    client = Minitest::Mock.new
    client.expect(:collection, [{ '2' => 101 }], ['search/Ticket/', Hash])
    client.expect(:get, { 'id' => 101, 'entities_id' => 999 }, ['Ticket/101'])
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: client)
    assert_equal 'partial', run.state
    assert_equal 0, JrcServiceDesk::GlpiTicketSnapshot.where(glpi_connection: @connection).count
    assert_equal 'entity_mismatch', run.coverage.fetch('0').fetch('error')
  end

  def test_config_change_invalidates_old_projection
    row = JrcServiceDesk::GlpiTicketSnapshot.create!(account: @account, glpi_connection: @connection, unit: @unit,
      remote_id: 101, entity_id: 0, connection_version: @connection.lock_version, payload: { 'title' => 'Old' }, observed_at: Time.current)
    assert_includes JrcServiceDesk::GlpiTicketSnapshot.current_for(@connection), row
    @connection.update!(categories: [{ id: 1, name: 'New', entity_id: 0 }])
    assert_empty JrcServiceDesk::GlpiTicketSnapshot.current_for(@connection)
  end

  def test_cross_account_projection_is_invalid
    other = Account.create!(name: 'Other projection', status: 'active')
    row = JrcServiceDesk::GlpiTicketSnapshot.new(account: other, glpi_connection: @connection, unit: @unit,
      remote_id: 101, entity_id: 0, connection_version: 0, payload: {}, observed_at: Time.current)
    refute row.valid?
    assert row.errors[:glpi_connection].any?
  end

  def test_duplicate_ticket_prevents_complete_coverage
    client = Minitest::Mock.new
    client.expect(:collection, [{ '2' => 101 }, { '2' => 101 }], ['search/Ticket/', Hash])
    client.expect(:get, { 'id' => 101, 'entities_id' => 0 }, ['Ticket/101'])
    client.expect(:collection, [], ['Ticket/101/Ticket_User/'])
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: client)
    assert_equal 'partial', run.state
    assert_equal 'source_changed', run.coverage.fetch('0').fetch('error')
  end

  def test_remote_denial_is_not_an_empty_success
    client = Object.new
    def client.collection(*)
      raise JrcServiceDesk::Glpi::Error.new('ERROR_RIGHT_MISSING', 403)
    end
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: client)
    assert_equal 'partial', run.state
    assert_equal 'ERROR_RIGHT_MISSING', run.coverage.fetch('0').fetch('error')
  end

  def test_denied_detail_does_not_hide_later_readable_tickets
    client = Object.new
    def client.collection(*)
      [{ '2' => 101 }, { '2' => 102 }]
    end
    def client.get(path)
      raise JrcServiceDesk::Glpi::Error.new('ERROR_RIGHT_MISSING', 403) if path == 'Ticket/101'

      { 'id' => 102, 'entities_id' => 0, 'name' => 'Readable' }
    end
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: client)
    assert_equal 'partial', run.state
    assert_equal 2, run.coverage.fetch('0').fetch('observed')
    assert_equal 1, run.coverage.fetch('0').fetch('indexed')
    assert_equal 102, JrcServiceDesk::GlpiTicketSnapshot.where(glpi_connection: @connection).sole.remote_id
  end
end
