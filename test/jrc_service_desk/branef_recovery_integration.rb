# frozen_string_literal: true

require_relative 'branef_resolution_integration'

class BranefRecoveryIntegrationTest < BranefResolutionIntegrationTest
  def test_preview_does_not_keep_a_unit_permission_after_it_is_revoked
    incoming('Synthetic permission revocation')
    @conversation.update!(status: :open)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    assert request.preview.fetch(:routes).any?
    JrcServiceDesk::UnitMembership.where(account_user: @member).destroy_all
    assert_raises(JrcServiceDesk::BranefResolution::Invalid) do
      request.submit(configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan')
    end
    assert_equal 'open', @conversation.branef_attendances.open.sole.reload.state
    assert_empty ticket_creations
  end

  def test_operator_without_an_operational_unit_is_rejected_before_staging
    incoming('Synthetic permission check')
    @conversation.update!(status: :open)
    JrcServiceDesk::UnitMembership.where(account_user: @member).destroy_all
    assert_raises(Pundit::NotAuthorizedError) do
      request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
      request.submit(configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan')
    end
    assert @conversation.reload.open?
    assert_equal 'open', @conversation.branef_attendances.open.sole.state
    assert_empty ticket_creations
  end

  def test_recovery_preserves_protocol_and_creates_only_once_after_confirmed_absence
    incoming('Synthetic recovery request')
    @conversation.update!(status: :open)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'plan' }
    attendance = request.submit(params)
    original_protocol = attendance.protocol
    attendance.update!(state: 'needs_attention', error_code: 'forbidden')
    reads = []
    original_get = @remote.method(:get)
    @remote.define_singleton_method(:get) do |path, *arguments|
      if path == 'search/Ticket/'
        reads << arguments.first.fetch('is_deleted')
        { 'totalcount' => 0, 'data' => nil }
      else
        original_get.call(path, *arguments)
      end
    end
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      recovered = request.submit(params)
      assert_equal attendance.id, recovered.id
      assert_equal 'queued', recovered.state
      assert_equal [0, 1], reads
      assert_equal original_protocol, recovered.protocol
      assert_equal @member.id, recovered.resolution.dig('recovery', 'account_user_id')
      JrcServiceDesk::BranefResolutionJob.perform_now(recovered.id)
      assert_equal 'confirmed', recovered.reload.state, recovered.error_code
      request.submit(params)
      assert_equal 1, ticket_creations.size
    end
  end

  def test_recovery_does_not_retry_a_remote_match
    incoming('Synthetic existing request')
    @conversation.update!(status: :open)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    params = { configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic existing', intent: 'plan' }
    attendance = request.submit(params)
    attendance.update!(state: 'needs_attention', error_code: 'forbidden')
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      assert_raises(JrcServiceDesk::Glpi::Error) { request.submit(params) }
    end
    assert_equal 'needs_attention', attendance.reload.state
    assert_empty ticket_creations
  end
end
