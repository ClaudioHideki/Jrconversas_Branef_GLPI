# frozen_string_literal: true

require 'minitest/autorun'

module JrcServiceDesk
  module Glpi; end
end
require_relative '../../app/services/jrc_service_desk/glpi/closed_ticket_reuse'

class GlpiClosedTicketReuseTest < Minitest::Test
  Snapshot = Struct.new(:active, :remote_id, :connection_version, :entity_id, :unit_id, :observed_at, :payload)

  def setup
    @now = Time.utc(2026, 12, 21, 16)
    @stamp = '2026-12-20 14:02:31'
    @item = { 'id' => 101, 'status' => 6, 'updated_at' => @stamp, 'technician' => 'T1', 'group' => 'N3' }
    @snapshot = Snapshot.new(true, 101, 8, 0, 9, @now - 60,
                             @item.merge('date_mod' => @stamp, 'entities_id' => 0, 'actor_scope_available' => true))
  end

  def allowed?
    JrcServiceDesk::Glpi::ClosedTicketReuse.allowed?(@snapshot, @item, entity: 0, unit: 9, version: 8, now: @now)
  end

  def test_requires_a_verified_recent_closed_snapshot
    assert allowed?
    @now += 86_400
    refute allowed?
  end

  def test_missing_or_changed_values_require_a_new_read
    { 'updated_at' => nil, 'technician' => 'T2', 'group' => 'N2', 'status' => 5, 'id' => 102 }.each do |key, value|
      old = @item[key]
      @item[key] = value
      refute allowed?
      @item[key] = old
    end
    %i[entity_id unit_id connection_version remote_id active observed_at].each do |attribute|
      old = @snapshot[attribute]
      @snapshot[attribute] = nil
      refute allowed?
      @snapshot[attribute] = old
    end
    @snapshot.payload['actor_scope_available'] = false
    refute allowed?
  end
end
