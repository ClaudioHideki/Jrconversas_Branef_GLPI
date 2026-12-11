# frozen_string_literal: true

require_relative 'intake_source_fixture'

class InactivityAssignedGroupSource < IntakeGlpiSource
  attr_accessor :assigned_group_id, :assigned_status, :assigned_priority

  def initialize
    super
    @assigned_group_id = 20
    @assigned_status = 2
  end

  def write!(verb, type, id, input)
    result = super
    if verb == :post && type == 'Ticket'
      row = rows.fetch("Ticket/#{result.fetch('id')}")
      row['status'] = assigned_status
      row['_groups_id_assign'] = assigned_group_id if assigned_group_id
      row['priority'] = assigned_priority if assigned_priority
    end
    result
  end
end
