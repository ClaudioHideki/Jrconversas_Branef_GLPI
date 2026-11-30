# frozen_string_literal: true

require_relative 'glpi_test_helper'
require_relative 'glpi_source_fixture'
require 'minitest/mock'

class GlpiResponseQualityTest < Minitest::Test
  def test_weighted_response_grade_and_partial_evidence
    rubric = JrcServiceDesk::Glpi::ResponseQuality
    response = { 'percent' => 100, 'message_id' => 'ITILFollowup/12', 'observation' => 'Resposta registrada' }
    assessments = rubric::WEIGHTS.transform_values { response.dup }
    messages = [{ id: 'ITILFollowup/12', role: 'operator' }, { id: 'Ticket/12', role: 'customer' }]
    assert_equal [60.0, 100, 'excellent'], rubric.evaluate(assessments, messages).values_at(:points, :score, :classification)

    assessments['understanding']['percent'] = 50
    assessments['courtesy']['percent'] = 50
    assessments['writing']['percent'] = 50
    assert_equal [42.5, 71, 'regular'], rubric.evaluate(assessments, messages).values_at(:points, :score, :classification)

    assessments['courtesy'] = response.merge('percent' => nil, 'message_id' => nil)
    assert_nil rubric.evaluate(assessments, messages)[:score]

    assessments['courtesy'] = response.merge('message_id' => 'Ticket/12')
    assert_raises(JrcNico::RuntimeClient::Error) { rubric.evaluate(assessments, messages) }
  end
end

class GlpiSentimentTimeoutTest < Minitest::Test
  def test_only_the_exact_sentiment_post_has_the_inference_budget
    refute(Rails.application.middleware.any? { |entry| entry.klass == JrcGlpiSentimentTimeout })
    captured = []
    middleware = JrcGlpiSentimentTimeout.new(lambda do |env|
      captured << env.fetch(Rack::Timeout::ENV_INFO_KEY).timeout
      [200, {}, []]
    end)
    path = '/api/v1/accounts/3/jrc_service_desk/glpi/tickets/4152/sentiment'
    middleware.call('REQUEST_METHOD' => 'POST', 'PATH_INFO' => path)
    middleware.call('REQUEST_METHOD' => 'GET', 'PATH_INFO' => path)
    middleware.call('REQUEST_METHOD' => 'POST', 'PATH_INFO' => "#{path}/other")
    middleware.call('REQUEST_METHOD' => 'POST', 'PATH_INFO' => path.sub('/tickets/4152', '/tickets/0'))
    ordinary = Rack::Timeout.new(->(_) {}).service_timeout
    assert_equal [100, ordinary, ordinary, ordinary], captured
  end
end

class GlpiSentimentSource < GlpiCommandSource
  attr_accessor :interactions, :assigned_user_id
  attr_reader :searches

  def initialize
    super
    @searches = []
    @assigned_user_id = 900
    rows['Ticket/101'].merge!('date' => '2026-09-30 12:00:00', 'date_mod' => '2026-10-20 12:00:00',
                              'content' => 'Outside period', 'users_id_recipient' => 77)
    @interactions = [
      { 'id' => 101, 'items_id' => 101, 'itemtype' => 'Ticket', 'users_id' => 77, 'is_private' => 0,
        'date_creation' => '2026-10-01 00:00:00', 'content' => '<p>Obrigado</p>' },
      { 'id' => 102, 'items_id' => 101, 'itemtype' => 'Ticket', 'users_id' => 900, 'is_private' => 1,
        'date_creation' => '2026-10-20 12:00:00', 'content' => 'Private, never send' },
      { 'id' => 103, 'items_id' => 101, 'itemtype' => 'Ticket', 'users_id' => 900, 'is_private' => 0,
        'date_creation' => '2026-11-01 00:00:00', 'content' => 'Outside exclusive end' }
    ]
  end

  def collection(path, parameters = {}, **_options)
    return rows.select { |key, _| key.start_with?('Ticket/') }.values.deep_dup if path == 'Ticket/'
    if path == 'search/Ticket/'
      @searches << parameters.deep_dup
      return rows.select { |key, _| key.start_with?('Ticket/') }.values.map { |row| { '2' => row.fetch('id') } }
    end
    return interactions.deep_dup if path == 'Ticket/101/ITILFollowup/'
    if path == 'Ticket/101/Ticket_User/'
      return [{ 'id' => 1, 'tickets_id' => 101, 'users_id' => 77, 'type' => 1 },
              { 'id' => 2, 'tickets_id' => 101, 'users_id' => assigned_user_id, 'type' => 2 }]
    end

    super
  end

  def get(path, parameters = {})
    return { 'session' => { 'glpiID' => 900, 'glpiactiveentities' => [0] } } if path == 'getFullSession/'
    if path == 'listSearchOptions/Ticket/'
      return { '2' => { 'table' => 'glpi_tickets', 'field' => 'id' }, '15' => { 'table' => 'glpi_tickets', 'field' => 'date' },
               '19' => { 'table' => 'glpi_tickets', 'field' => 'date_mod' }, '80' => { 'table' => 'glpi_entities', 'field' => 'completename' } }
    end
    if path == 'search/Ticket/'
      @searches << parameters.deep_dup
      ids = rows.select { |key, _| key.start_with?('Ticket/') }.values.map { |row| row.fetch('id') }
      return { 'totalcount' => ids.size, 'data' => ids.empty? ? [] : [{ '2' => ids.max }] }
    end

    super
  end
end

class GlpiHistoricalSentimentTest < GlpiIntegrationTest
  def setup
    super
    @source = GlpiSentimentSource.new
    @analysis = JrcServiceDesk::Glpi::HistoricalSentiment.new(
      access: JrcServiceDesk::Glpi::Access.new(@identity), from: '2026-10-01', to: '2026-11-01'
    )
  end

  def test_interactive_candidates_include_older_opening_dates_and_never_call_inference
    JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: @source)
    result = @analysis.candidate_page(filters: { 'page' => 1, 'per_page' => 25 })
    assert_equal [101], (result.fetch(:items).map { |row| row.fetch('id') })
    assert_equal 1, result.fetch(:meta).fetch(:total)
    assert_empty @source.writes
  end

  def test_batch_captures_every_authorized_candidate_and_prevents_duplicate_running_batches
    (201..226).each do |id|
      @source.rows["Ticket/#{id}"] = @source.rows.fetch('Ticket/101').merge('id' => id)
    end
    JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: @source)
    service = JrcServiceDesk::Glpi::SentimentBatch.new
    access = JrcServiceDesk::Glpi::Access.new(@identity)
    filters = { 'from' => '2026-10-01', 'to' => '2026-11-01' }
    batch = service.prepare(access: access, values: filters)
    assert_equal 27, batch.total
    assert_equal [101] + (201..226).to_a, batch.items.order(:remote_id).pluck(:remote_id)
    assert_equal batch.id, service.latest(access: access).id
    assert_equal 27, service.rows(batch: batch, access: access, page: 1).fetch(:total)
    error = assert_raises(JrcServiceDesk::Glpi::Error) { service.prepare(access: access, values: filters) }
    assert_equal 'sentiment_batch_active', error.code

    first = batch.items.order(:id).first
    first.update!(state: 'running', updated_at: 20.minutes.ago)
    client = Object.new
    client.define_singleton_method(:session) { |read_only:, &block| raise unless read_only; block.call }
    result = ->(ticket_id:, **_options) { { ticket_id: ticket_id, status: 'no_public_text' } }
    analysis = Object.new
    analysis.define_singleton_method(:analyze, result)
    JrcServiceDesk::Glpi::HistoricalSentiment.stub(:new, analysis) do
      JrcServiceDesk::Glpi::Client.stub(:new, client) { service.step(batch) }
    end
    assert_equal 'interrupted', first.reload.error
    assert_equal({ 'failed' => 1, 'no_public_text' => 1, 'queued' => 25 }, batch.receipt.fetch(:counts))
    assert_equal 'cancelled', service.cancel(batch: batch).state
    assert_equal 25, batch.receipt.fetch(:counts).fetch('cancelled')
    assert_empty @source.writes
  end

  def test_candidates_include_older_tickets_with_interactions_but_exclude_other_entities_and_deleted
    @source.rows['Ticket/202'] = @source.rows['Ticket/101'].merge('id' => 202, 'entities_id' => 999)
    @source.rows['Ticket/303'] = @source.rows['Ticket/101'].merge('id' => 303, 'is_deleted' => 1)
    assert_equal [101], @analysis.candidates(client: @source).fetch(:ticket_ids)
    assert_includes @source.searches.first.fetch('criteria'),
                    { 'field' => 19, 'searchtype' => 'morethan', 'value' => '2026-09-30 23:59:59', 'link' => 'AND' }
    assert_equal 'DESC', @source.searches.first.fetch('order')
    assert_equal 'ASC', @source.searches.last.fetch('order')
    assert_includes @source.searches.last.fetch('criteria'), { 'field' => 2, 'searchtype' => 'contains', 'value' => '<=303', 'link' => 'AND' }
    assert_empty @source.writes
  end

  def test_public_period_projection_preserves_real_qualified_ids_and_excludes_private_notes_even_for_admin
    @source.interactions << @source.interactions.first.merge(
      'id' => 104, 'users_id' => 900, 'content' => 'Technical response: teste@example.invalid, 11222333000181 e (11) 99999-0000.'
    )
    @source.interactions << @source.interactions.first.except('is_private').merge('id' => 105, 'content' => 'Unconfirmed visibility')
    payloads = []
    client = Object.new
    client.define_singleton_method(:sentiment) do |payload|
      payloads << payload
      { 'model' => 'synthetic', 'usage' => { 'input_tokens' => 12, 'output_tokens' => 9, 'total_tokens' => 21 },
        'report' => { 'evidence' => [{ 'message_id' => 'ITILFollowup/101' }] } }
    end
    metered = ->(**_arguments, &block) { block.call(nil, nil) }
    result = JrcNico::OperationalInference.stub(:metered, metered) do
      JrcNico::RuntimeClient.stub(:new, client) { @analysis.analyze(client: @source, ticket_id: 101) }
    end
    assert_equal [{ id: 'ITILFollowup/101', role: 'customer', content: 'Obrigado' },
                  { id: 'ITILFollowup/104', role: 'unknown',
                    content: 'Technical response: [e-mail], [documento] e [telefone].' }], payloads.first.fetch(:messages)
    assert_equal({ system: 'glpi', resource_type: 'Ticket', resource_id: '101' }, payloads.first.fetch(:source))
    assert_equal ['ITILFollowup/101', 'ITILFollowup/104'], result.fetch(:source_window).fetch(:references)
    assert_equal [[77, 'customer'], [900, 'unknown']], result.fetch(:author_records).pluck(:author_id, :role)
    conversation = result.fetch(:conversation)
    conversation_messages = conversation.map { |row| row.slice(:id, :role, :content) }
    assert_equal payloads.first.fetch(:messages), conversation_messages
    assert_equal [77, 900], conversation.pluck(:author_id)
    assert_equal [false, false], conversation.pluck(:truncated)
    assert_equal '2026-10-01T00:00:00Z', Time.iso8601(conversation.first.fetch(:occurred_at)).utc.iso8601
    assert_equal 77, result.fetch(:ticket_metadata).fetch('users_id_recipient')
    refute result.fetch(:ticket_metadata).key?('content')
    refute(result.fetch(:author_records).any? { |record| record.key?(:content) })
    assert result.fetch(:inferred)
    assert_equal 21, result.fetch(:usage).fetch('total_tokens')
    assert_empty @source.writes
  end

  def test_selected_ticket_scope_needs_no_dates_and_includes_public_history_before_and_after_the_list_period
    analysis = JrcServiceDesk::Glpi::HistoricalSentiment.new(access: JrcServiceDesk::Glpi::Access.new(@identity), scope: 'ticket')
    payloads = []
    runtime = Object.new
    runtime.define_singleton_method(:sentiment) do |payload|
      payloads << payload
      { 'model' => 'synthetic-account-provider', 'usage' => { 'input_tokens' => 12, 'output_tokens' => 9, 'total_tokens' => 21 },
        'report' => { 'evidence' => [{ 'message_id' => 'Ticket/101' }] } }
    end
    result = JrcNico::OperationalInference.stub(:metered, ->(**_args, &block) { block.call(nil, nil) }) do
      JrcNico::RuntimeClient.stub(:new, runtime) { analysis.analyze(client: @source, ticket_id: 101) }
    end
    assert_equal %w[Ticket/101 ITILFollowup/101 ITILFollowup/103], payloads.first.fetch(:messages).pluck(:id)
    assert_equal 'ticket', result.fetch(:period).fetch(:scope)
    refute(payloads.first.fetch(:messages).any? { |row| row[:content].include?('Private') })
    assert_empty @source.writes
    assert_raises(ArgumentError) do
      JrcServiceDesk::Glpi::HistoricalSentiment.new(access: JrcServiceDesk::Glpi::Access.new(@identity), scope: 'ticket', from: '2026-10-01', to: '2026-11-01')
    end
  end

  def test_no_public_text_never_invokes_inference
    @source.interactions.first['is_private'] = 1
    @source.rows['Ticket/101']['_groups_id_assign'] = 4
    JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: @source)
    snapshot = JrcServiceDesk::GlpiTicketSnapshot.current_for(@connection).find_by!(remote_id: 101)
    snapshot.update!(payload: snapshot.payload.merge('technician' => 'Assigned operator', 'group' => 'Assigned team'))
    JrcNico::OperationalInference.stub(:metered, ->(**) { flunk 'Inference must not run' }) do
      result = @analysis.analyze(client: @source, ticket_id: 101)
      assert_equal 'no_public_text', result.fetch(:status)
      assert_equal 101, result.fetch(:ticket_metadata).fetch('id')
      assert_equal ['Assigned operator', 'Assigned team'], result.fetch(:ticket_metadata).values_at('technician', 'group')
      assert_empty result.fetch(:conversation)
      snapshot.update!(payload: snapshot.payload.merge('date_mod' => 'older-version'))
      result = @analysis.analyze(client: @source, ticket_id: 101)
      assert_equal [nil, nil], result.fetch(:ticket_metadata).values_at('technician', 'group')
      access = JrcServiceDesk::Glpi::Access.new(@identity)
      service = JrcServiceDesk::Glpi::SentimentBatch.new
      batch = service.prepare(access: access, values: { 'from' => '2026-10-01', 'to' => '2026-11-01' })
      JrcServiceDesk::Glpi::Client.stub(:new, @source) do
        service.step(batch)
        item = batch.items.sole
        assert_equal 'no_public_text', item.state
        [item.result, item.result.slice('ticket_id', 'status', 'period')].each do |saved|
          item.update!(result: saved)
          detail = service.detail(batch: batch, access: access, id: 101)
          assert_equal 101, detail.fetch('ticket_metadata').fetch('id')
          assert_empty detail.fetch('conversation')
        end
        @source.interactions.first['is_private'] = 0
        error = assert_raises(JrcServiceDesk::Glpi::Error) { service.detail(batch: batch, access: access, id: 101) }
        assert_equal 'source_changed', error.code
      end
    end
    assert_empty @source.writes
  end

  def test_batch_rehydrates_only_the_original_masked_conversation_without_a_second_inference
    @source.interactions.first['content'] = 'Contato teste@example.invalid'
    JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: @source)
    access = JrcServiceDesk::Glpi::Access.new(@identity)
    service = JrcServiceDesk::Glpi::SentimentBatch.new
    batch = service.prepare(access: access, values: { 'from' => '2026-10-01', 'to' => '2026-11-01' })
    answer = { 'model' => 'synthetic', 'usage' => {}, 'report' => { 'evidence' => [] } }
    runtime = Minitest::Mock.new
    runtime.expect(:sentiment, answer, [Hash])
    JrcServiceDesk::Glpi::Client.stub(:new, @source) do
      JrcNico::OperationalInference.stub(:metered, ->(**_args, &block) { block.call(nil, nil) }) do
        JrcNico::RuntimeClient.stub(:new, runtime) { service.step(batch) }
      end
      runtime.verify
      item = batch.items.sole
      assert_equal 'analyzed', item.state
      refute item.result.key?('conversation')
      refute_includes item.result.to_json, 'Contato'
      row = service.rows(batch: batch, access: access, page: 1).fetch(:items).sole
      refute row.key?(:conversation)
      refute_includes row.to_json, 'Contato'
      assert_equal 101, row.fetch('ticket_metadata').fetch('id')
      refute row.key?('supervision_alert')
      item.update!(result: item.result.deep_merge('report' => { 'risks' => [nil] }))
      invalid = service.rows(batch: batch, access: access, page: 1).fetch(:items).sole
      refute invalid.key?('supervision_alert')
      [[], ['Signal recorded']].each do |risks|
        item.update!(result: item.result.deep_merge('report' => { 'risks' => risks }))
        updated = service.rows(batch: batch, access: access, page: 1).fetch(:items).sole
        assert_equal risks.any?, updated.fetch('supervision_alert')
        refute_includes updated.to_json, 'Signal recorded'
      end
      [item.result, item.result.except('ticket_metadata').merge('source_window' => item.result.fetch('source_window').except('conversation_digest'))].each do |saved|
        item.update!(result: saved)
        detail = service.detail(batch: batch, access: access, id: 101)
        assert_equal ['Contato [e-mail]'], detail.fetch('conversation').pluck(:content)
        assert_equal 77, detail.fetch('ticket_metadata').fetch('users_id_recipient')
      end
      old_messages = [{ id: 'ITILFollowup/101', role: 'customer', content: 'Contato teste@example.invalid' }]
      original = item.result.except('author_records', 'assignment')
      original['source_window']['digest'] = Digest::SHA256.hexdigest(old_messages.to_json)
      item.update!(result: original)
      old_detail = service.detail(batch: batch, access: access, id: 101)
      assert_equal ['Contato [e-mail]'], old_detail.fetch('conversation').pluck(:content)
      prefix = "#{'A' * 989} "
      @source.interactions.first['content'] = "#{prefix}teste@example.invalid - outside model window"
      old_messages.first[:content] = @source.interactions.first['content'].first(1000)
      bounded = original.deep_dup
      bounded['source_window'].merge!('truncated_records' => 1, 'digest' => Digest::SHA256.hexdigest(old_messages.to_json))
      item.update!(result: bounded)
      old_detail = service.detail(batch: batch, access: access, id: 101)
      assert_equal ["#{prefix}[e-mail]"], old_detail.fetch('conversation').pluck(:content)
      @source.interactions.first['content'] = 'Changed after assessment'
      error = assert_raises(JrcServiceDesk::Glpi::Error) { service.detail(batch: batch, access: access, id: 101) }
      assert_equal 'source_changed', error.code
    end
  end

  def test_only_unambiguous_current_operator_names_are_displayed_and_never_stored_or_sent_to_inference
    @source.assigned_user_id = 88
    @source.interactions.first['users_id'] = 88
    mapping = { 'account_user_id' => @member.id, 'glpi_user_id' => 88 }
    @connection.update!(user_mappings: [mapping])
    access = JrcServiceDesk::Glpi::Access.new(@identity)
    JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member, client: @source)
    service = JrcServiceDesk::Glpi::SentimentBatch.new
    batch = service.prepare(access: access, values: { 'from' => '2026-10-01', 'to' => '2026-11-01' })
    answer = { 'model' => 'synthetic', 'usage' => {}, 'report' => { 'evidence' => [] } }
    runtime = Minitest::Mock.new
    runtime.expect(:sentiment, answer) { |payload| !payload.to_json.include?(@user.name) }
    JrcServiceDesk::Glpi::Client.stub(:new, @source) do
      JrcNico::OperationalInference.stub(:metered, ->(**_args, &block) { block.call(nil, nil) }) do
        JrcNico::RuntimeClient.stub(:new, runtime) { service.step(batch) }
      end
      runtime.verify
      item = batch.items.sole
      refute_includes item.result.to_json, @user.name
      detail = service.detail(batch: batch, access: access, id: 101).deep_stringify_keys
      assert_equal [@user.name, 'operator', 88], detail.fetch('conversation').sole.values_at('author_name', 'role', 'author_id')
      assert_equal @user.name, detail.fetch('author_records').sole.fetch('author_name')
      assert_equal @user.name, detail.fetch('ticket_metadata').fetch('technician')
      legacy = item.result.deep_dup
      legacy['author_records'].first['content'] = 'Unlisted field'
      legacy['ticket_metadata']['description'] = 'Unlisted field'
      item.update!(result: legacy)
      row = service.rows(batch: batch, access: access, page: 1).fetch(:items).sole
      refute_includes row.to_json, 'Unlisted field'
      assert_equal @user.name, row.fetch('author_records').sole.fetch('author_name')
      assert_equal @user.name, row.fetch('ticket_metadata').fetch('technician')
    end
    second = User.new(name: 'Different operator', email: "#{SecureRandom.hex(8)}@example.invalid", password: 'Synthetic-Only123!', provider: 'email')
    second.skip_confirmation!
    second.save!
    second_member = AccountUser.create!(account: @account, user: second, role: 'agent')
    @connection.update!(user_mappings: [mapping, mapping.merge('account_user_id' => second_member.id)])
    current = JrcServiceDesk::Glpi::Access.new(@identity)
    assert_empty JrcServiceDesk::Glpi::HistoricalSentiment.operator_names(current, [88])
    @connection.update!(user_mappings: [mapping, { 'glpi_user_id' => 99, 'account_user_id' => second_member.id }])
    current = JrcServiceDesk::Glpi::Access.new(@identity)
    names = JrcServiceDesk::Glpi::HistoricalSentiment.operator_names(current, [88])
    assert_equal({ 88 => @user.name }, names)
    assert_nil JrcServiceDesk::Glpi::HistoricalSentiment.assigned_label([88, 99], names)
    names = JrcServiceDesk::Glpi::HistoricalSentiment.operator_names(current, [88, 99])
    assert_equal "#{@user.name}, #{second.name}", JrcServiceDesk::Glpi::HistoricalSentiment.assigned_label([88, 99], names)
  end

  def test_cross_entity_lookup_is_denied_before_inference
    @source.rows['Ticket/101']['entities_id'] = 999
    assert_raises(Pundit::NotAuthorizedError) { @analysis.analyze(client: @source, ticket_id: 101) }
    assert_empty @source.writes
  end

  def test_partial_month_uses_the_configured_source_timezone_in_search_criteria
    @connection.update!(timezone: 'America/Sao_Paulo')
    Time.stub(:current, Time.utc(2026, 11, 23, 15, 0, 0)) do
      analysis = JrcServiceDesk::Glpi::HistoricalSentiment.new(
        access: JrcServiceDesk::Glpi::Access.new(@identity), from: '2026-11-01', to: '2026-12-01'
      )
      result = analysis.candidates(client: @source)
      assert_equal '2026-11-23T12:00:00-03:00', result.fetch(:period).fetch(:to_exclusive)
      assert result.fetch(:period).fetch(:partial)
      assert_includes @source.searches.first.fetch('criteria'),
                      { 'field' => 15, 'searchtype' => 'lessthan', 'value' => '2026-11-23 12:00:00', 'link' => 'AND' }
    end
  end

  def test_a_window_that_loses_its_captured_ticket_never_reports_a_false_empty_history
    error = assert_raises(JrcServiceDesk::Glpi::Error) do
      @source.stub(:collection, []) { @analysis.candidates(client: @source) }
    end
    assert_equal 'source_changed', error.code
    assert_empty @source.writes
  end
end
