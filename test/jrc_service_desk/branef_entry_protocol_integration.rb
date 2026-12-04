# frozen_string_literal: true

require_relative 'intake_ura_menu_clock_integration'

class BranefEntryProtocolIntegrationTest < IntakeUraMenuClockIntegrationTest
  def setup
    super
    @secret = SecureRandom.hex(32)
    @prior_secret = ENV['BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256']
    ENV['BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256'] = Digest::SHA256.hexdigest(@secret)
    @definition = @account.custom_attribute_definitions.create!(attribute_key: 'branef_ura_protocol_challenge',
      attribute_display_name: 'Correlação do protocolo', attribute_display_type: :text, attribute_model: :conversation_attribute)
  end

  def teardown
    ENV['BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256'] = @prior_secret
    super
  end

  def read(action, challenge = nil, secret: @secret)
    @http.get("/api/v1/branef/ura_protocol/#{action}", params: challenge ? { challenge: challenge } : {},
              headers: { 'Authorization' => "Bearer #{secret}" })
    @http.response
  end

  def issue
    result = read('challenge')
    assert_equal 200, result.status
    result.body
  end

  def effect(challenge, id: SecureRandom.uuid, proof: SecureRandom.uuid)
    metadata = JrcFlowEffects::Resources.metadata(@definition, 'attribute')
    { 'organization_id' => @organization, 'operation_id' => id, 'dispatch_proof' => proof,
      'inbox_id' => @inbox.id.to_s, 'remote_contact_id' => @conversation.contact_id.to_s,
      'expected_control_revision' => @conversation.reload.jrc_effect_control_revision.to_s, 'operation' => 'attribute',
      'resource_id' => @definition.id.to_s, 'resource_revision' => metadata.fetch(:revision), 'value_json' => challenge.to_json }
  end

  def bind(input)
    JrcFlowEffects::Apply.new(account: @account, user: @user, access_token: @access_token).call(@conversation.display_id, input)
  end

  def test_protocol_lookup_matches_first_incoming_once_and_preserves_menu_clock
    demand_ids = JrcServiceDesk::IntakeDemand.where(conversation: @conversation).ids
    mirror('incoming', 'Entrada de teste')
    attendance = @conversation.branef_attendances.open.sole
    first = issue
    second = issue
    assert_equal 404, read('lookup', first).status
    input = effect(first)
    assert_equal bind(input).id, bind(input).id
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(second)) }
    assert_equal 404, read('lookup', second).status
    assert_equal attendance.protocol, read('lookup', first).body
    assert_equal attendance.protocol, read('lookup', first).body
    assert_empty @conversation.messages.outgoing
    mirror('outgoing', "Seu protocolo de atendimento é #{attendance.protocol}.")
    mirror('outgoing', MENU)
    assert_equal 'armed', attendance.reload.resolution.dig('ura_wait', 'state')
    assert_equal 404, read('lookup', first).status
    assert_equal demand_ids, JrcServiceDesk::IntakeDemand.where(conversation: @conversation).ids
  end

  def test_protocol_lookup_requires_bearer_and_declines_changed_contact_activity
    assert_equal 401, read('challenge', secret: 'incorrect').status
    mirror('incoming', 'Entrada de teste')
    key = issue
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(key.reverse)) }
    bind(effect(key))
    assert_equal 401, read('lookup', key, secret: 'incorrect').status
    mirror('incoming', 'Escolha de teste')
    assert_equal 404, read('lookup', key).status
  end

  def test_protocol_lookup_handles_mirror_lag_but_refuses_an_earlier_cycle
    early = issue
    mirror('incoming', 'Primeira entrada')
    bind(effect(early))
    prior = @conversation.branef_attendances.open.sole
    assert_equal prior.protocol, read('lookup', early).body
    stale = issue
    prior.update!(closed_at: Time.current, state: 'confirmed')
    mirror('incoming', 'Entrada de outro ciclo')
    assert_equal 404, read('lookup', early).status
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(stale)) }
    fresh = issue
    bind(effect(fresh))
    assert_equal @conversation.branef_attendances.open.sole.protocol, read('lookup', fresh).body
  end

  def test_protocol_lookup_ignores_unbound_attribute_and_human_intervention
    mirror('incoming', 'Entrada de teste')
    key = issue
    @conversation.update!(custom_attributes: @conversation.custom_attributes.merge('branef_ura_protocol_challenge' => key))
    assert_equal 404, read('lookup', key).status
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(key)) }
    assert_nil @conversation.branef_attendances.open.sole.protocol_challenge_digest
  end

  def test_protocol_lookup_rejects_changed_scope_expiry_and_human_takeover
    mirror('incoming', 'Entrada de teste')
    key = issue
    bind(effect(key))
    assert_equal 200, read('lookup', key).status
    assert_equal 'no-store', @http.response.headers['Cache-Control']
    original_scope = ENV.fetch('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = '1/1/1/invalid'
    assert_equal 404, read('lookup', key).status
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = original_scope
    travel(181.seconds) { assert_equal 404, read('lookup', key).status }
    @conversation.update!(assignee_id: @user.id)
    @conversation.update!(assignee_id: nil)
    assert_equal 404, read('lookup', key).status
  ensure
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = original_scope if original_scope
  end

  def test_protocol_lookup_concurrent_grants_only_one_binding
    mirror('incoming', 'Entrada de teste')
    keys = [issue, issue]
    inputs = keys.map { |key| effect(key) }
    ready = Queue.new
    start = Queue.new
    workers = inputs.map do |input|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          bind(input)
          :bound
        rescue ArgumentError, Pundit::NotAuthorizedError
          :blocked
        end
      end
    end
    workers.size.times { ready.pop }
    workers.size.times { start << true }
    assert_equal [:blocked, :bound], workers.map(&:value).sort
    assert_equal [200, 404], keys.map { |key| read('lookup', key).status }.sort
  end
end
