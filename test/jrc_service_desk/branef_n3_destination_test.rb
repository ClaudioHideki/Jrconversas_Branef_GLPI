# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../app/services/jrc_service_desk/branef_resolution/workflow'
require_relative '../../app/services/jrc_service_desk/branef_resolution/ticket_destination'

class BranefN3DestinationTest < Minitest::Test
  class Destination
    include JrcServiceDesk::BranefResolution::TicketDestination

    attr_reader :calls

    def initialize
      @reference = Struct.new(:values).new({ 'remote_id' => 101 })
      @attendance = Struct.new(:protocol).new('SYNTHETIC')
      @selection = { 'n3_group_id' => 3 }
      @calls = []
      @rows = [{ 'tickets_id' => 101, 'type' => 2, 'groups_id' => 1 },
               { 'tickets_id' => 102, 'type' => 2, 'groups_id' => 3 },
               { 'tickets_id' => 101, 'type' => 1, 'groups_id' => 3 }]
    end

    def escalate
      confirm_escalation!
    end

    def with_client
      yield self
    end

    def collection(path)
      raise ArgumentError unless path == 'Ticket/101/Group_Ticket/'

      @rows
    end

    def apply(operation, fields, key)
      @calls << [operation, fields, key]
      @rows << fields.merge('tickets_id' => 101)
    end
  end

  def test_escalation_adds_one_responsible_group_and_preserves_the_existing_group
    destination = Destination.new
    2.times { destination.escalate }
    assert_equal [['group.create', { 'groups_id' => 3, 'type' => 2 }, 'branef-resolution/SYNTHETIC/escalate']], destination.calls
    assert_equal 1, destination.collection('Ticket/101/Group_Ticket/').first.fetch('groups_id')
  end
end
