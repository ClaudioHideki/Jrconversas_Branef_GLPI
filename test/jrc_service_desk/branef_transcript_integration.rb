# frozen_string_literal: true

require_relative 'branef_ticket_actions_integration'

class BranefTranscriptIntegrationTest < BranefTicketActionsIntegrationTest
  def test_handoff_keeps_only_customer_and_human_dialogue_in_the_ticket
    incoming('Synthetic URA choice')
    write_message(:outgoing, @user, 'Synthetic robot menu')
    transfer_to_human
    incoming('Synthetic customer explanation after transfer')
    write_message(:outgoing, @user, 'Synthetic human answer')
    write_message(:outgoing, @user, 'Synthetic private note', private: true)

    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Synthetic human request')
      content = @remote.rows.fetch("Ticket/#{attendance.remote_id}").fetch('content')
      assert_includes content, 'Synthetic customer explanation after transfer'
      assert_includes content, 'Synthetic human answer'
      refute_includes content, 'Synthetic URA choice'
      refute_includes content, 'Synthetic robot menu'
      refute_includes content, 'Synthetic private note'
      assert attendance.resolution.key?('human_handoff')
      dialogue = JrcServiceDesk::BranefResolution::Transcript.new(attendance).public_dialogue
      assert_equal ['Synthetic customer explanation after transfer', 'Synthetic human answer'], dialogue.map(&:content)
    end
  end

  def test_planned_then_solved_keeps_the_handoff_boundary_and_does_not_repeat_history
    incoming('Synthetic original menu choice')
    transfer_to_human
    incoming('Synthetic first human-stage message')
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic support', intent: 'plan' }
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = request.submit(params)
      JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id)
      incoming('Synthetic final customer confirmation')
      write_message(:outgoing, @user, 'Synthetic final human answer')
      request.submit(params.merge(intent: 'resolve'))
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      contents = @remote.writes.filter_map { |verb, type, _, input| input['content'] if verb == :post && %w[Ticket ITILFollowup].include?(type) }
      assert_equal 1, ticket_creations.size
      assert_equal 5, @remote.rows.fetch("Ticket/#{attendance.reload.remote_id}").fetch('status')
      refute_includes contents.join, 'Synthetic original menu choice'
      assert_equal 1, contents.join.scan('Synthetic first human-stage message').size
      assert_equal 1, contents.join.scan('Synthetic final customer confirmation').size
      assert attendance.resolution.key?('human_handoff')
    end
  end

  def test_legacy_handoff_uses_the_authenticated_receipt_without_inventing_a_boundary
    incoming('Synthetic legacy robot choice')
    transfer_to_human(receipt: true)
    attendance = @conversation.branef_attendances.open.sole
    attendance.update!(resolution: attendance.resolution.except('human_handoff'))
    incoming('Synthetic legacy customer explanation')
    write_message(:outgoing, @user, 'Synthetic legacy human answer')
    result = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic legacy support', intent: 'plan'
    )
    refute_includes result.transcript, 'Synthetic legacy robot choice'
    assert_includes result.transcript, 'Synthetic legacy customer explanation'
    assert_includes result.transcript, 'Synthetic legacy human answer'
  end

  private

  def transfer_to_human(receipt: false)
    team = @account.teams.create!(name: 'Synthetic transcript team', allow_auto_assign: false)
    input = @arguments.fetch('input').merge('identifier' => '', 'email' => '', 'description' => '')
    args = @arguments.merge('configuration_id' => @delivery_configuration.id, 'configuration_revision' => @delivery_configuration.revision,
      'command' => 'service_desk_handoff', 'phase' => 'handoff', 'episode_key' => SecureRandom.uuid,
      'target' => { 'team_id' => team.id, 'agent_id' => nil }, 'input' => input)
    @conversation.update!(status: :pending, team_id: nil, assignee_id: nil)
    operation = SecureRandom.uuid
    if receipt
      effect = { 'organization_id' => @organization, 'integration_id' => @integration, 'operation_id' => operation,
                 'dispatch_proof' => SecureRandom.uuid, 'inbox_id' => @inbox.id.to_s, 'remote_contact_id' => @conversation.contact_id.to_s,
                 'expected_control_revision' => @conversation.reload.jrc_effect_control_revision.to_s,
                 'operation' => 'domain', 'value_json' => JSON.generate(args) }
      JrcFlowEffects::Apply.new(account: @account, user: @user, access_token: @access_token).call(@conversation.display_id, effect)
    else
      @conversation.with_lock do
        JrcServiceDesk::Intake::Handoff.new.call(authority: @authority, conversation: @conversation, arguments: args, operation_id: operation)
      end
    end
  end
end
