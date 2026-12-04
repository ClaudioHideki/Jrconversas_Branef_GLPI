# frozen_string_literal: true

require_relative 'intake_ura_menu_clock_integration'

class BranefEntryProtocolIntegrationTest < IntakeUraMenuClockIntegrationTest
  def setup
    super
    @secret = SecureRandom.hex(32)
    @prior_secret = ENV.fetch('BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256', nil)
    @prior_protocol_scope = ENV.fetch('BRANEF_URA_PROTOCOL_SCOPE', nil)
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = [@account.id, @inbox.id, @conversation.contact_id].join('/')
    ENV['BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256'] = Digest::SHA256.hexdigest(@secret)
    @definition = @account.custom_attribute_definitions.create!(
      attribute_key: 'branef_ura_protocol_challenge', attribute_display_name: 'Correlação do protocolo',
      attribute_display_type: :text, attribute_model: :conversation_attribute
    )
  end

  def teardown
    ENV['BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256'] = @prior_secret
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = @prior_protocol_scope
    super
  end

  def read(action, challenge = nil, secret: @secret)
    @http.get(
      "/api/v1/branef/ura_protocol/#{action}",
      params: challenge ? { challenge: challenge } : {}, headers: { 'Authorization' => "Bearer #{secret}" }
    )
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

  def current_attendance = @conversation.branef_attendances.open.sole
  def demand_ids = JrcServiceDesk::IntakeDemand.where(conversation: @conversation).ids
  def lookup_status(key) = read('lookup', key).status
  def lookup_protocol(key) = read('lookup', key).body

  def verify_one_claim(key)
    other = issue
    assert_equal 404, lookup_status(key)
    input = effect(key)
    assert_equal bind(input).id, bind(input).id
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(other)) }
    assert_equal 404, lookup_status(other)
  end

  def test_protocol_lookup_matches_first_incoming_once_and_preserves_menu_clock
    initial_demands = demand_ids
    mirror('incoming', 'Entrada de teste')
    attendance = current_attendance
    first = issue
    verify_one_claim(first)
    2.times { assert_equal attendance.protocol, lookup_protocol(first) }
    assert_empty @conversation.messages.outgoing
    mirror('outgoing', "Seu protocolo de atendimento é #{attendance.protocol}.")
    mirror('outgoing', MENU)
    assert_equal 'armed', attendance.reload.resolution.dig('ura_wait', 'state')
    assert_equal 404, lookup_status(first)
    assert_equal initial_demands, demand_ids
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
    prior = current_attendance
    assert_equal prior.protocol, lookup_protocol(early)
    stale = issue
    prior.update!(closed_at: Time.current, state: 'confirmed')
    mirror('incoming', 'Entrada de outro ciclo')
    assert_equal 404, lookup_status(early)
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(stale)) }
    fresh = issue
    bind(effect(fresh))
    assert_equal current_attendance.protocol, lookup_protocol(fresh)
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
    assert_equal 200, lookup_status(key)
    assert_equal 'no-store', @http.response.headers['Cache-Control']
    original_scope = ENV.fetch('BRANEF_URA_PROTOCOL_SCOPE')
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = '1/1/1/invalid'
    assert_equal 404, lookup_status(key)
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = original_scope
    travel(181.seconds) { assert_equal 404, lookup_status(key) }
    @conversation.update!(assignee_id: @user.id)
    @conversation.update!(assignee_id: nil)
    assert_equal 404, lookup_status(key)
  ensure
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = original_scope if original_scope
  end

  def test_protocol_lookup_for_the_inbox_without_a_timer_scope
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = [@account.id, @inbox.id].join('/')
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, @test_config.id, @conversation.contact_id + 100].join('/')
    ENV.delete('BRANEF_URA_MENU_SHA256')
    mirror('incoming', 'Entrada fora do piloto do prazo')
    key = issue
    bind(effect(key))
    assert_equal current_attendance.protocol, lookup_protocol(key)
    mirror('outgoing', MENU)
    assert_nil current_attendance.resolution['ura_wait']
    assert_empty inactivity_demands
  end

  def test_protocol_lookup_two_customers_in_the_same_inbox_keep_distinct_greetings
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = [@account.id, @inbox.id].join('/')
    first = @conversation
    first_key = mirror_and_bind
    first_protocol = lookup_protocol(first_key)
    assert_equal current_attendance.protocol, first_protocol
    assert_equal 'entry', current_attendance.resolution.dig('ura_wait', 'state')
    @conversation = other_conversation(@inbox)
    second_key = mirror_and_bind
    assert_equal current_attendance.protocol, lookup_protocol(second_key)
    refute_equal first_protocol, lookup_protocol(second_key)
    assert_nil current_attendance.resolution['ura_wait']
    assert_equal first_protocol, lookup_protocol(first_key)
  ensure
    @conversation = first if first
  end

  def test_protocol_lookup_preserves_other_inboxes_and_rejects_foreign_organization
    original = @conversation
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = [@account.id, @inbox.id].join('/')
    mirror('incoming', 'Entrada sintética')
    key = issue
    assert_raises(Pundit::NotAuthorizedError) { bind(effect(key).merge('organization_id' => SecureRandom.uuid)) }
    assert_equal 404, lookup_status(key)
    foreign = Inbox.create!(account: @account, channel: Channel::Api.create!(account: @account), name: 'Outra caixa sintética')
    @conversation = other_conversation(foreign)
    mirror('incoming', 'Outra caixa')
    assert_empty @conversation.branef_attendances.open
  ensure
    @conversation = original if original
  end

  def mirror_and_bind
    mirror('incoming', 'Entrada sintética')
    key = issue
    bind(effect(key))
    key
  end

  def test_protocol_lookup_requires_the_same_service_principal_as_the_entry
    mirror('incoming', 'Entrada de teste')
    key = issue
    foreign = User.new(name: 'Serviço alternativo', email: "#{SecureRandom.hex(8)}@example.invalid",
                       password: 'Synthetic-Test-Only123!', provider: 'email')
    foreign.skip_confirmation!
    foreign.save!
    AccountUser.create!(account: @account, user: foreign, role: 'administrator')
    wrong_authority = JrcFlowEffects::Apply.new(account: @account, user: foreign, access_token: AccessToken.find_or_create_by!(owner: foreign))
    assert_raises(Pundit::NotAuthorizedError) { wrong_authority.call(@conversation.display_id, effect(key)) }
    assert_equal 404, lookup_status(key)
    bind(effect(key))
    assert_equal current_attendance.protocol, lookup_protocol(key)
  end

  def other_conversation(inbox)
    contact = Contact.create!(account: @account, name: 'Outro solicitante sintético')
    route = ContactInbox.create!(contact: contact, inbox: inbox, source_id: SecureRandom.uuid)
    Conversation.create!(account: @account, inbox: inbox, contact: contact, contact_inbox: route, status: :pending)
  end

  def test_protocol_lookup_concurrent_grants_only_one_binding
    mirror('incoming', 'Entrada de teste')
    keys = [issue, issue]
    outcomes = concurrent_claims(keys.map { |key| effect(key) })
    assert_equal [:blocked, :bound], outcomes.sort
    assert_equal [200, 404], keys.map { |key| lookup_status(key) }.sort
  end

  def concurrent_claims(inputs)
    pool = ActiveRecord::Base.connection_pool
    warmed = Array.new(2) { pool.checkout }
    begin
      warmed.each { |connection| connection.select_value('SELECT 1') }
    ensure
      warmed.each { |connection| pool.checkin(connection) }
    end
    backends = Queue.new
    start = Queue.new
    workers = inputs.map { |input| claim_worker(pool, input, backends, start) }
    Timeout.timeout(30) do
      assert_equal 2, Array.new(2) { backends.pop }.uniq.size
      2.times { start << true }
      workers.map(&:value)
    end
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each(&:join)
  end

  def claim_worker(pool, input, backends, start)
    identity = { account_id: @account.id, user_id: @user.id, token_id: @access_token.id, display_id: @conversation.display_id }
    Thread.new do
      pool.with_connection do |connection|
        backends << connection.select_value('SELECT pg_backend_pid()')
        start.pop
        command = JrcFlowEffects::Apply.new(account: Account.find(identity[:account_id]), user: User.find(identity[:user_id]),
                                            access_token: AccessToken.find(identity[:token_id]))
        command.call(identity[:display_id], input)
        :bound
      rescue Pundit::NotAuthorizedError
        :blocked
      rescue ArgumentError => e
        raise unless e.message == 'control_changed'

        :blocked
      end
    end
  end
end
