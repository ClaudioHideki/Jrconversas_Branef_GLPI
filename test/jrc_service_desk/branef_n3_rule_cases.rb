# frozen_string_literal: true

module BranefN3RuleCases
  def test_rule_replacing_n3_and_promoting_status_creates_only_one_ticket
    overridden_escalation
    assert_equal 1, ticket_creations.size
    assert_equal 1, (@remote.writes.count { |verb, type, *| verb == :post && type == 'Group_Ticket' })
    assert_equal 1, @remote.rows.fetch('Ticket/501').fetch('status')
    assert_equal 'confirmed', @conversation.branef_attendances.last.state
  end

  def test_escalation_does_not_reset_a_ticket_already_taken_by_a_technician
    overridden_escalation(taken: true)
    assert_equal 1, ticket_creations.size
    assert_equal 2, @remote.rows.fetch('Ticket/501').fetch('status')
    assert_not_equal 'confirmed', @conversation.branef_attendances.last.state
  end

  def overridden_escalation(taken: false)
    incoming('Synthetic rule conflict')
    @conversation.update!(status: :open, assignee: @user)
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = '21'
    @remote.rows['Group/21'] = @remote.rows.fetch('Group/20').merge('id' => 21)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic escalation',
               protocol: request.preview.fetch(:protocol), requester_email: 'client@example.org', intent: 'plan' }
    original = @remote.method(:create_item)
    apply_rules = lambda do |type, input|
      result = original.call(type, input)
      row = @remote.rows.fetch('Ticket/501')
      row['_groups_id_assign'] = 20 if type == 'Ticket'
      if type == 'Group_Ticket'
        row['status'] = 2
        row['users_id_lastupdater'] = 900
        row['_users_id_assign'] = 77 if taken
      end
      result
    end
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      @remote.stub(:create_item, apply_rules) do
        attendance = request.submit(params)
        2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      end
    end
  ensure
    ENV.delete('BRANEF_GLPI_N3_GROUP_ID')
  end
end
