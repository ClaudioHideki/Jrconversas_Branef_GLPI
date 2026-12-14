# frozen_string_literal: true

require_relative 'branef_sla_readback_integration'

class BranefSlaReviewIntegrationTest < BranefSlaReadbackIntegrationTest
  def self.runnable_methods = super & instance_methods(false).map(&:to_s)

  def setup
    super
    @remote.rows['SLA/31'].merge!('number_time' => 36, 'definition_time' => 'hour')
  end

  def test_review_of_source_and_comparable_tickets_reconciles_the_original_creation
    with_reviewable_ticket do |attendance, command, access|
      payload = command.request_payload.deep_dup
      fingerprint = command.fingerprint
      writes = @remote.writes.size
      review(command, access, attendance)
      assert_equal 'indeterminate', command.reload.state
      assert_equal writes, @remote.writes.size
      JrcServiceDesk::BranefResolution::WrittenRecovery.new(attendance, @identity).call!
      assert_original_audit(command, payload, fingerprint)
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_same_source_ticket(attendance)
    end
  end

  def test_resolver_after_review_solves_the_same_ticket
    with_reviewable_ticket do |attendance, command, access, request, params|
      review(command, access, attendance)
      JrcServiceDesk::BranefResolution::WrittenRecovery.new(attendance, @identity).call!
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      incoming('Synthetic final confirmation')
      request.submit(params.merge(intent: 'resolve', solution: 'Synthetic issue resolved'))
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
      assert_same_source_ticket(attendance)
      assert_equal 5, @remote.rows.fetch('Ticket/501')['status']
    end
  end

  { 'category' => ['itilcategories_id', 999], 'entity' => ['entities_id', 999],
    'channel' => ['requesttypes_id', 7], 'priority' => ['priority', 6],
    'sla' => ['slas_id_ttr', 30], 'deleted' => ['is_deleted', 1] }.each do |label, (field, value)|
    define_method("test_reference_with_changed_#{label}_cannot_approve_the_source") do
      with_reviewable_ticket do |attendance, command, access|
        @remote.rows['Ticket/603'][field] = value
        assert_raises(ArgumentError, Pundit::NotAuthorizedError) { review(command, access, attendance) }
        assert_equal 'indeterminate', command.reload.state
        assert_nil command.result['source_sla_review']
        assert_equal 1, ticket_creations.size
      end
    end
  end

  def test_repeated_or_missing_references_do_not_count_as_three_comparables
    with_reviewable_ticket do |attendance, command, access|
      assert_raises(ArgumentError) { review(command, access, attendance, ids: [601, 601, 602]) }
      assert_raises(ArgumentError) { review(command, access, attendance, ids: [601, 602]) }
      assert_equal 'indeterminate', command.reload.state
      assert_nil command.result['source_sla_review']
    end
  end

  def test_review_cannot_replace_protocol_identity_or_an_unknown_remote_id
    with_reviewable_ticket do |attendance, command, access|
      assert_raises(ArgumentError) { review(command, access, attendance, protocol: 'JRC-999-999') }
      command.update!(remote_id: nil)
      assert_raises(ArgumentError) { review(command, access, attendance) }
      assert_nil command.result['source_sla_review']
      assert_equal 1, ticket_creations.size
    end
  end

  def test_definition_changed_after_review_stays_uncertain_without_another_post
    with_reviewable_ticket do |attendance, command, access|
      review(command, access, attendance)
      @remote.rows['SLA/31']['number_time'] = 48
      assert_raises(JrcServiceDesk::Glpi::Error) do
        JrcServiceDesk::BranefResolution::WrittenRecovery.new(attendance, @identity).call!
      end
      assert_equal 'indeterminate', command.reload.state
      assert_equal 'needs_attention', attendance.reload.state
      assert_equal 1, ticket_creations.size
    end
  end

  def test_review_does_not_approve_an_unrelated_title_or_content_change
    with_reviewable_ticket do |attendance, command, access|
      review(command, access, attendance)
      @remote.rows['Ticket/501']['name'] = 'Synthetic changed title'
      assert_raises(JrcServiceDesk::Glpi::Error) do
        JrcServiceDesk::BranefResolution::WrittenRecovery.new(attendance, @identity).call!
      end
      assert_equal 'indeterminate', command.reload.state
      assert_equal 1, ticket_creations.size
    end
  end

  def test_review_is_not_inherited_by_another_command
    with_reviewable_ticket do |attendance, command, access|
      review(command, access, attendance)
      receipt = JrcServiceDesk::Glpi::Execute.new(client_factory: ->(_) { @remote }).call(
        access: access, operation: 'ticket.create', target_id: nil, entity_id: 0,
        attributes: { 'name' => 'Synthetic other request', 'content' => 'Synthetic description', 'slas_id_ttr' => 30,
                      'status' => 3, 'requesttypes_id' => 8 },
        idempotency_key: 'branef-resolution/JRC-999-998/plan/create', planned_intake_status: true
      )
      assert_equal 'indeterminate', receipt[:state]
      assert_nil receipt.dig(:result, 'source_sla_review')
    end
  end

  def test_another_account_cannot_review_the_source
    with_reviewable_ticket do |attendance, command, access|
      ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = (@account.id + 100).to_s
      assert_raises(Pundit::NotAuthorizedError) { review(command, access, attendance) }
      assert_nil command.reload.result['source_sla_review']
      assert_equal 'indeterminate', command.state
    end
  end

  def test_non_administrator_cannot_approve_the_review
    with_reviewable_ticket do |attendance, command, access|
      @member.update!(role: 'agent')
      assert_raises(Pundit::NotAuthorizedError) { review(command, access, attendance) }
      assert_nil command.reload.result['source_sla_review']
      assert_equal 'indeterminate', command.state
    end
  end

  private

  def assert_original_audit(command, payload, fingerprint)
    assert_equal 'succeeded', command.reload.state
    assert_equal payload, command.request_payload
    assert_equal fingerprint, command.fingerprint
    assert_equal [601, 602, 603], command.result.fetch('source_sla_review').fetch('reference_ids')
    assert_equal 'reviewed_source_selection', command.result.fetch('source_sla_review').fetch('basis')
  end

  def assert_same_source_ticket(attendance)
    assert_equal 'confirmed', attendance.reload.state
    assert_equal 501, attendance.remote_id
    assert_equal 31, @remote.rows.fetch('Ticket/501')['slas_id_ttr']
    assert_equal 1, ticket_creations.size
  end

  def with_reviewable_ticket
    with_planned_ticket do |attendance, request, params|
      command = creation_command(attendance)
      assert_equal 'needs_attention', attendance.reload.state
      assert_equal 'indeterminate', command.state
      [601, 602, 603].each do |id|
        @remote.rows["Ticket/#{id}"] = @remote.rows.fetch('Ticket/501').merge('id' => id, 'status' => 5)
      end
      yield attendance, command, JrcServiceDesk::Glpi::Access.new(@identity).ready!, request, params
    end
  end

  def review(command, access, attendance, ids: [601, 602, 603], protocol: attendance.protocol)
    JrcServiceDesk::BranefResolution::SlaReview.new(access: access, reviewer: access, command: command,
                                                protocol: protocol, reference_ids: ids).call!
  end
end
