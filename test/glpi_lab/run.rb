# frozen_string_literal: true

raise 'Laboratory confirmation required' unless ENV['GLPI_LAB_CONFIRM'] == 'isolated-synthetic'
ENV['JRC_BROKER_ENABLED'] = 'true'
require_relative '../jrc_service_desk/intake_test_helper'
require_relative 'transport'
require 'json'
require 'stringio'
require 'csv'

GlpiLabTransport.install!

module GlpiLabEvidence
  FIXTURES = JSON.parse(File.read(File.expand_path('.runtime/out/fixtures.json', __dir__)))
  raise 'Wrong GLPI laboratory version' unless FIXTURES.fetch('version') == '10.0.18'
  RESULTS = {}
  CHECKS = []
  OBSERVATIONS = {}
  REQUIRED = begin
    operations = %w[ticket.create ticket.update ticket.assign ticket.transfer ticket.priority ticket.sla ticket.plan ticket.branef_new ticket.pause ticket.resume
                    ticket.close ticket.reopen ticket.solve ticket.delete ticket.restore validation.request validation.decide]
    %w[followup task].each { |family| %w[create update delete].each { |verb| operations << "#{family}.#{verb}" } }
    %w[actor group supplier asset problem_link change_link knowledge_link document_link].each do |family|
      %w[create delete].each { |verb| operations << "#{family}.#{verb}" }
    end
    %w[problem change].each do |family|
      %w[create update delete assign priority pause resume close reopen solve].each { |verb| operations << "#{family}.#{verb}" }
      %w[task followup actor group].each do |child|
        (child == 'actor' || child == 'group' ? %w[create delete] : %w[create update delete]).each do |verb|
          operations << "#{family}_#{child}.#{verb}"
        end
      end
    end
    operations += %w[change_validation.request change_validation.decide]
    %w[knowledge category template].each { |family| %w[create update delete].each { |verb| operations << "#{family}.#{verb}" } }
    %w[mandatory hidden predefined].each { |family| %w[create delete].each { |verb| operations << "template_#{family}.#{verb}" } }
    (operations + ['document.upload']).freeze
  end
end

class GlpiLaboratoryTest < GlpiIntegrationTest
  def test_actual_service_asset_discovery_and_administrative_delete_discover_restore
    ticket_id = nil
    source do |client|
      @fixture_client = client
      ticket_id = fixture_object('Ticket')
      candidates = JrcServiceDesk::Glpi::AssetQuery.new.call(access: access, client: client,
        filters: { 'ticket_id' => ticket_id, 'asset_type' => 'Computer', 'search' => 'BRANEF LAB COMPUTER' })
      asset = candidates.fetch(:items).find { |row| row['id'].to_i == @fixtures.fetch('catalogues').fetch('computer') }
      refute_nil asset
      target = JrcServiceDesk::Glpi::AssetQuery.new.find(access: access, client: client, id: asset['id'],
        filters: { 'ticket_id' => ticket_id, 'asset_type' => 'Computer' })
      assert_equal 'BRANEF LAB COMPUTER', target.fetch('name')
    end
    deleted = @executor.call(access: access, operation: 'ticket.delete', target_id: ticket_id, entity_id: 0,
      attributes: {}, idempotency_key: SecureRandom.uuid, reason: 'Synthetic trash discovery regression')
    assert_equal 'succeeded', deleted[:state], deleted.inspect
    http = ActionDispatch::Integration::Session.new(Rails.application)
    base = "/api/v1/accounts/#{@account.id}/jrc_service_desk/glpi"
    headers = @user.create_new_auth_token.merge('X-JRC-GLPI-Connection-Id' => @connection.id.to_s,
      'X-JRC-GLPI-Connection-Version' => @connection.lock_version.to_s)
    http.get("#{base}/trash", headers: headers, params: { search: 'SYNTHETIC Ticket' })
    assert_equal 200, http.response.status, http.response.body
    found = JSON.parse(http.response.body).fetch('items').find { |row| row['id'].to_i == ticket_id }
    refute_nil found, 'Deleted synthetic record must be discoverable without an exact-ID URL'
    assert_equal true, found.fetch('is_deleted')
    http.get("#{base}/trash/#{ticket_id}", headers: headers)
    assert_equal 200, http.response.status, http.response.body
    detail = JSON.parse(http.response.body)
    assert_equal 1, detail.fetch('ticket').fetch('is_deleted').to_i
    restored = @executor.call(access: access, operation: 'ticket.restore', target_id: ticket_id, entity_id: 0,
      attributes: {}, idempotency_key: SecureRandom.uuid, expected_version: detail.fetch('source_version'))
    assert_equal 'succeeded', restored[:state], restored.inspect
    http.get("#{base}/trash", headers: headers, params: { search: ticket_id.to_s })
    assert_equal 200, http.response.status
    refute JSON.parse(http.response.body).fetch('items').any? { |row| row['id'].to_i == ticket_id }
    source do |client|
      assert_equal 0, client.get("Ticket/#{ticket_id}").fetch('is_deleted').to_i
      assert JrcServiceDesk::Glpi::TicketQuery.new(access, { 'search' => ticket_id.to_s }).all(client).any? { |row| row['id'].to_i == ticket_id }
    end
    GlpiLabEvidence::CHECKS << 'actual typed asset discovery/detail and administrative delete/discover/detail/confirmed restore'
  end

  FileUpload = Struct.new(:tempfile, :original_filename, :content_type)

  def setup
    super
    @fixtures = GlpiLabEvidence::FIXTURES
    mappings = [{ entity_id: 0, unit_id: @unit.id }]
    %w[support child].each do |name|
      unit = JrcServiceDesk::Unit.create!(account: @account, operator_company: @operator, name: "Synthetic #{name}", code: name, active: true)
      mappings << { entity_id: @fixtures.fetch('entities').fetch(name), unit_id: unit.id }
    end
    @connection.update!(base_url: 'https://glpi.example.invalid:14443/apirest.php',
      app_token: @fixtures.fetch('app_token'), user_token: @fixtures.fetch('user_token'),
      primary_source: true, entity_mappings: mappings,
      user_mappings: [{ account_user_id: @member.id, glpi_user_id: @fixtures.fetch('technical_user_id') }])
    @executor = JrcServiceDesk::Glpi::Execute.new
  end

  def access
    JrcServiceDesk::Glpi::Access.new(@identity)
  end

  def source(&block)
    JrcServiceDesk::Glpi::Client.new(@connection).session(&block)
  end

  def test_real_version_root_scope_complete_pagination_and_private_visibility
    source do |client|
      assert_equal '10.0.18', client.get('getGlpiConfig/').fetch('cfg_glpi').fetch('version')
      assert_equal @fixtures.fetch('technical_user_id'), client.get('getFullSession/').fetch('session').fetch('glpiID').to_i
      root = @fixtures.fetch('tickets').fetch('root')
      assert_equal 0, client.get("Ticket/#{root}").fetch('entities_id').to_i
      %w[ITILFollowup TicketTask].each do |type|
        rows = client.collection("Ticket/#{root}/#{type}/").to_a
        assert_equal 205, rows.size
        assert_equal 205, rows.map { |row| row.fetch('id') }.uniq.size
        assert_equal 1, rows.count { |row| row['is_private'].to_i == 1 }
      end
      rows = JrcServiceDesk::Glpi::TicketQuery.new(access, {}).all(client)
      refute_includes rows.map { |row| row.fetch('id').to_i }, @fixtures.fetch('tickets').fetch('foreign')
      @member.update!(role: 'agent')
      JrcServiceDesk::UnitMembership.create!(account: @account, unit: @unit, account_user: @member, active: true)
      %w[followups tasks].each do |kind|
        result = JrcServiceDesk::Glpi::ResourceQuery.new.related(access: access, client: client, kind: kind, ticket_id: root)
        assert_equal 204, result.fetch(:items).size
        refute result.fetch(:items).any? { |row| row['is_private'].to_i == 1 }
      end
    end
    GlpiLabEvidence::CHECKS << 'actual root0, 205 followups, 205 tasks, private visibility and entity scope'
  end

  def test_new_incident_keeps_the_assigned_support_group_and_status_on_replay
    previous = ENV['BRANEF_GLPI_N3_GROUP_ID']
    group = @fixtures.fetch('catalogues').fetch('group')
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = group.to_s
    fields = operation_attributes('ticket.create').merge('status' => 1, '_groups_id_assign' => group)
    executor = JrcServiceDesk::Glpi::AutomationCommand::NewEscalation.new
    key = SecureRandom.uuid
    before = GlpiLabTransport::ITEM_MUTATIONS[:post]
    ids = 2.times.map do
      receipt = executor.call(access: access, operation: 'ticket.create', target_id: nil, entity_id: 0,
                              attributes: fields, idempotency_key: key)
      assert_equal 'succeeded', receipt.fetch(:state), receipt[:error_code]
      receipt.fetch(:remote_id)
    end
    assert_equal before + 1, GlpiLabTransport::ITEM_MUTATIONS[:post]
    assert_equal 1, ids.uniq.size
    source do |client|
      ticket = client.get("Ticket/#{ids.first}")
      assert_equal 1, ticket.fetch('type').to_i
      assert_equal 1, ticket.fetch('status').to_i
      assignments = client.collection("Ticket/#{ids.first}/Group_Ticket/").select { |row| row['type'].to_i == 2 }
      assert_equal [group.to_i], assignments.map { |row| row.fetch('groups_id').to_i }
    end
    GlpiLabEvidence::CHECKS << 'new incident with one assigned group and one POST on replay'
  ensure
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = previous
  end

  def test_real_limited_profile_and_foreign_unit_denials
    @connection.update!(user_token: @fixtures.fetch('limited_token'))
    source do |client|
      own = @fixtures.fetch('tickets').fetch('limited_own')
      assert_equal own, client.get("Ticket/#{own}").fetch('id').to_i
      error = assert_raises(JrcServiceDesk::Glpi::Error) { client.get("Ticket/#{@fixtures.fetch('tickets').fetch('root')}") }
      assert_equal 403, error.http_status
    end
    before = GlpiLabTransport::ITEM_MUTATIONS[:post]
    receipt = @executor.call(access: access, operation: 'ticket.create', target_id: nil, entity_id: 0,
      attributes: { 'name' => 'Synthetic forbidden write', 'content' => 'Synthetic', 'type' => 1, 'urgency' => 3, 'impact' => 3 },
      idempotency_key: SecureRandom.uuid)
    assert_equal 'rejected', receipt.fetch(:state)
    assert_equal 'operation_not_permitted', receipt.fetch(:error_code)
    assert_equal before, GlpiLabTransport::ITEM_MUTATIONS[:post]
    @connection.update!(user_token: @fixtures.fetch('user_token'))
    source do |client|
      foreign = @fixtures.fetch('tickets').fetch('foreign')
      assert_equal foreign, client.get("Ticket/#{foreign}").fetch('id').to_i
      assert_raises(Pundit::NotAuthorizedError) do
        JrcServiceDesk::Glpi::ResourceQuery.new.raw(access: access, client: client, kind: 'tickets', id: foreign)
      end
    end
    GlpiLabEvidence::CHECKS << 'actual limited source profile and JRC foreign-unit refusals'
  end

  def test_actual_projection_and_overview_remain_derived_and_dated
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member)
    assert_equal 'complete', run.state, "Synthetic synchronization: #{run.coverage.values.filter_map { |entry| entry['error'] if entry.is_a?(Hash) }.uniq}"
    snapshots = JrcServiceDesk::GlpiTicketSnapshot.current_for(@connection)
    assert snapshots.exists?(remote_id: @fixtures.fetch('tickets').fetch('root'), entity_id: 0)
    refute snapshots.exists?(remote_id: @fixtures.fetch('tickets').fetch('foreign'))
    assert_equal 0, JrcServiceDesk::Ticket.where(account: @account).count
    overview = JrcServiceDesk::Glpi::Overview.new
    assert_equal overview.list(access: access, filters: {}).fetch(:meta).fetch(:total), overview.call(access: access, filters: {}).fetch(:total)
    assert overview.call(access: access, filters: {}).fetch(:observed_at)
    GlpiLabEvidence::CHECKS << 'actual derived projection, root mapping, dated consistent overview, no native copies'
  end

  def test_raw_api_narrow_default_is_different_from_all_permitted_entities
    @connection.update!(user_token: @fixtures.fetch('narrow_token'))
    client = JrcServiceDesk::Glpi::Client.new(@connection)
    # Deliberately use raw initSession here to observe GLPI's own default before
    # any future Client.session selection logic. This still uses the real Client
    # HTTP/parser and the exact-host laboratory transport.
    session = client.send(:request, :get, 'initSession/', auth: true)
    client.instance_variable_set(:@session_token, session.fetch('session_token'))
    begin
      active = client.get('getActiveEntities/').fetch('active_entity')
      observation = { active_entity: active.fetch('id').to_i,
        active_entities: active.fetch('active_entities').map { |row| row.fetch('id').to_i } }
      GlpiLabEvidence::OBSERVATIONS['raw_default_entity'] = observation
      assert_equal @fixtures.fetch('entities').fetch('support'), active.fetch('id').to_i
      refute_includes active.fetch('active_entities').map { |row| row.fetch('id').to_i }, 0
      permitted = client.get('getMyEntities/', 'is_recursive' => 'true').fetch('myentities').map { |row| row.fetch('id').to_i }
      observation[:permitted_entities] = permitted
      assert_includes permitted, 0
      narrow = JrcServiceDesk::Glpi::TicketQuery.new(access, {}).all(client).map { |row| row.fetch('id').to_i }
      observation[:root_visible_before_all_selection] = narrow.include?(@fixtures.fetch('tickets').fetch('root'))
      refute_includes narrow, @fixtures.fetch('tickets').fetch('root')
      # GLPI 10.0.18 uses omitted entities_id for the literal internal 'all';
      # sending the string 'all' is cast to integer0 by its API implementation.
      assert_equal true, client.send(:request, :post, 'changeActiveEntities/', body: { 'is_recursive' => true })
      broad = JrcServiceDesk::Glpi::TicketQuery.new(access, {}).all(client).map { |row| row.fetch('id').to_i }
      observation[:root_visible_after_all_selection] = broad.include?(@fixtures.fetch('tickets').fetch('root'))
      assert_includes broad, @fixtures.fetch('tickets').fetch('root')
      refute_includes broad, @fixtures.fetch('tickets').fetch('foreign')
      GlpiLabEvidence::CHECKS << 'raw narrow default excludes root despite permitted-root list; explicit all restores locally scoped query'
    ensure
      client.get('killSession/')
      client.instance_variable_set(:@session_token, nil)
    end
  end

  def test_short_lived_client_session_covers_explicit_mappings_from_narrow_default
    @connection.update!(user_token: @fixtures.fetch('narrow_token'))
    source do |client|
      allowed = client.get('getMyEntities/', 'is_recursive' => 'true').fetch('myentities').map { |row| row.fetch('id').to_i }
      assert_includes allowed, 0
      rows = JrcServiceDesk::Glpi::TicketQuery.new(access, {}).all(client).map { |row| row.fetch('id').to_i }
      active = client.get('getActiveEntities/').fetch('active_entity')
      GlpiLabEvidence::OBSERVATIONS['client_default_entity'] = { active_entity: active.fetch('id').to_i,
        active_entities: active.fetch('active_entities').map { |row| row.fetch('id').to_i }, permitted_entities: allowed,
        root_visible: rows.include?(@fixtures.fetch('tickets').fetch('root')) }
      assert_includes rows, @fixtures.fetch('tickets').fetch('root'), 'A fresh session must cover every authorized mapped entity, not only the source user default'
      refute_includes rows, @fixtures.fetch('tickets').fetch('foreign')
    end
    GlpiLabEvidence::CHECKS << 'short-lived Client session includes all explicitly mapped permitted entities from narrow user default'
  end

  def test_all_required_named_commands_against_real_glpi
    assert_equal GlpiLabEvidence::REQUIRED.sort, JrcServiceDesk::Glpi::OperationCatalogue::OPERATIONS.keys.sort
    failures = []
    source do |client|
      @fixture_client = client
      (GlpiLabEvidence::REQUIRED - ['document.upload']).each do |operation|
        begin
          descriptor = JrcServiceDesk::Glpi::OperationCatalogue.fetch(operation)
          if operation == 'ticket.branef_new'
            verify_new_escalation(client, operation)
            next
          end
          attributes = operation_attributes(operation)
          parent = descriptor[:parent] && fixture_object(descriptor[:parent])
          attributes['parent_id'] = parent if parent
          target = descriptor[:verb] == 'post' ? nil : fixture_target(operation, descriptor, parent)
          version_row = target ? client.get("#{descriptor[:type]}/#{target}") : parent && client.get("#{descriptor[:parent]}/#{parent}")
          if operation == 'ticket.plan'
            assert_raises(Pundit::NotAuthorizedError) do
              @executor.call(access: access, operation: operation, target_id: target, entity_id: 0, attributes: {},
                             idempotency_key: SecureRandom.uuid, expected_version: version_row.fetch('date_mod'))
            end
          end
          receipt = @executor.call(access: access, operation: operation, target_id: target, entity_id: 0,
            attributes: attributes, expected_version: version_row && version_row['date_mod'], branef_plan: operation == 'ticket.plan',
            idempotency_key: SecureRandom.uuid, reason: descriptor[:verb] == 'delete' ? 'Synthetic laboratory cleanup' : nil)
          GlpiLabEvidence::RESULTS[operation] = receipt.slice(:state, :error_code, :technical_user_id, :itemtype)
          assert_equal 'succeeded', receipt.fetch(:state), "#{operation}: #{receipt.slice(:state, :error_code).to_json}"
          assert_equal @fixtures.fetch('technical_user_id'), receipt.fetch(:technical_user_id)
          assert_equal @member.id.to_s, receipt.fetch(:initiator_account_user_id)
          assert receipt.fetch(:result).fetch('verified')
          verify_semantics(client, operation, receipt)
        rescue StandardError, Minitest::Assertion => error
          GlpiLabEvidence::RESULTS[operation] ||= { state: 'fixture_or_contract_error', error_code: error.respond_to?(:code) ? error.code : error.class.name }
          failures << "#{operation}: #{error.respond_to?(:code) ? error.code : error.message.to_s.first(180)}"
        end
      end
    end
    assert_empty failures, failures.join("\n")
    GlpiLabEvidence::CHECKS << 'all required named command verbs, source readbacks and technical/JRC authorship'
  end

  def test_actual_multipart_document_bytes_links_idempotency_and_unlink
    source do |client|
      @fixture_client = client
      first = fixture_object('Ticket')
      second = fixture_object('Ticket')
      bytes = "SYNTHETIC JRC GLPI DOCUMENT\n"
      file = FileUpload.new(StringIO.new(bytes), 'synthetic-lab.txt', 'text/plain')
      documents = JrcServiceDesk::Glpi::Documents.new
      key = SecureRandom.uuid
      receipt = documents.upload(access: access, ticket_id: first, file: file, idempotency_key: key)
      GlpiLabEvidence::RESULTS['document.upload'] = receipt.slice(:state, :error_code, :technical_user_id)
      assert_equal 'succeeded', receipt.fetch(:state), receipt.slice(:state, :error_code).to_json
      assert_equal @fixtures.fetch('technical_user_id'), receipt.fetch(:technical_user_id)
      assert_equal receipt.fetch(:id), documents.upload(access: access, ticket_id: first, file: file, idempotency_key: key).fetch(:id)
      id = receipt.fetch(:remote_id).to_i
      assert_equal bytes, documents.download(access: access, client: client, ticket_id: first, document_id: id).fetch(:bytes)
      link = @executor.call(access: access, operation: 'document_link.create', target_id: nil, entity_id: 0,
        attributes: { 'parent_id' => second, 'documents_id' => id }, idempotency_key: SecureRandom.uuid)
      assert_equal 'succeeded', link.fetch(:state)
      unlink = @executor.call(access: access, operation: 'document_link.delete', target_id: receipt.fetch(:result).fetch('link_id'), entity_id: 0,
        attributes: { 'parent_id' => first }, idempotency_key: SecureRandom.uuid)
      assert_equal 'succeeded', unlink.fetch(:state)
      assert_equal id, client.get("Document/#{id}").fetch('id').to_i
      assert_equal bytes, documents.download(access: access, client: client, ticket_id: second, document_id: id).fetch(:bytes)
      assert_raises(Pundit::NotAuthorizedError) { documents.download(access: access, client: client, ticket_id: first, document_id: id) }
    end
    GlpiLabEvidence::CHECKS << 'actual multipart file bytes, durable idempotency, shared link removal without file deletion'
  end

  def test_actual_async_export_has_fresh_one_use_proof_and_purges_on_local_revocation
    run = JrcServiceDesk::Glpi::SyncTickets.new.call(connection: @connection, actor: @member)
    assert_equal 'complete', run.state
    exporter = JrcServiceDesk::Glpi::Export.new
    record = exporter.prepare(access: access, filters: { 'search' => 'SYNTHETIC BRANEF root' })
    assert_equal 'queued', record.state
    assert_equal 1, record.total
    exporter.generate(id: record.id)
    assert_equal 'ready', record.reload.state, record.error_code
    csv = record.artifact.download
    assert_equal 2, CSV.parse(csv).size
    assert_equal @fixtures.fetch('tickets').fetch('root').to_s, CSV.parse(csv)[1][0]
    assert_equal 'verifying', exporter.download(access: access, id: record.id).state
    exporter.verify(id: record.id)
    assert record.reload.receipt.fetch(:can_download), record.error_code
    delivered = exporter.download(access: access, id: record.id)
    assert_equal record.id, delivered.id
    assert_equal csv, delivered.artifact.download
    refute record.reload.receipt.fetch(:can_download)
    @member.update!(role: 'agent')
    assert_raises(Pundit::NotAuthorizedError) { exporter.download(access: access, id: record.id) }
    refute record.reload.artifact.attached?
    GlpiLabEvidence::CHECKS << 'actual scoped CSV, async source verification, one-use proof, fresh native revocation purges artifact'
  end

  def test_transport_refuses_every_non_laboratory_target
    %w[http://glpi.example.invalid:14443/apirest.php/Ticket https://localhost:14443/apirest.php/Ticket
       https://glpi.example.invalid:443/apirest.php/Ticket https://glpi.example.invalid:14443/other
       https://user:secret@glpi.example.invalid:14443/apirest.php/Ticket https://customer.example.com/apirest.php/Ticket].each do |url|
      assert_raises(SecurityError) { GlpiLabTransport.target!(url) }
    end
    GlpiLabEvidence::CHECKS << 'test transport exact host, port, scheme, path, no userinfo, no proxy, trusted CA'
  end

  private

  def verify_new_escalation(client, operation)
    previous = ENV['BRANEF_GLPI_N3_GROUP_ID']
    group = @fixtures.fetch('catalogues').fetch('group')
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = group.to_s
    id = raw_create('Ticket', 'name' => '[JRC-1-123] Synthetic escalation', 'entities_id' => 0, 'status' => 2,
      'content' => 'Synthetic assignment', 'type' => 1, 'urgency' => 3, 'impact' => 3,
      '_users_id_requester' => @fixtures.fetch('technical_user_id'), '_groups_id_assign' => group)
    ticket = client.get("Ticket/#{id}")
    assert_equal 2, ticket.fetch('status').to_i
    params = { access: access, operation: operation, target_id: id, entity_id: 0, attributes: {},
               idempotency_key: 'branef-resolution/JRC-1-123/plan/new', expected_version: ticket.fetch('date_mod') }
    assert_raises(Pundit::NotAuthorizedError) { @executor.call(**params) }
    executor = JrcServiceDesk::Glpi::AutomationCommand::NewEscalation.new
    receipt = executor.call(**params)
    GlpiLabEvidence::RESULTS[operation] = receipt.slice(:state, :error_code, :technical_user_id, :itemtype)
    assert_equal 'succeeded', receipt.fetch(:state), receipt[:error_code].to_s
    assert_equal @fixtures.fetch('technical_user_id'), receipt.fetch(:technical_user_id)
    assert_equal @member.id.to_s, receipt.fetch(:initiator_account_user_id)
    assert receipt.fetch(:result).fetch('verified')
    assert_equal 1, client.get("Ticket/#{id}").fetch('status').to_i
    assert client.collection("Ticket/#{id}/Group_Ticket/").any? { |row| row['type'].to_i == 2 && row['groups_id'].to_i == group }
    assert_equal receipt[:remote_id], executor.call(**params)[:remote_id]
  ensure
    ENV['BRANEF_GLPI_N3_GROUP_ID'] = previous
  end

  def raw_create(type, attributes)
    response = @fixture_client.create_item(type, attributes)
    JrcServiceDesk::Input.id(response.fetch('id'))
  end

  def fixture_object(type)
    common = { 'name' => "SYNTHETIC #{type} #{SecureRandom.hex(5)}", 'entities_id' => 0 }
    case type
    when 'Ticket'
      raw_create(type, common.merge('content' => 'Synthetic disposable ticket', 'type' => 1, 'urgency' => 3, 'impact' => 3,
        '_users_id_requester' => @fixtures.fetch('technical_user_id')))
    when 'Problem', 'Change'
      raw_create(type, common.merge('content' => 'Synthetic disposable ITIL object', 'urgency' => 3, 'impact' => 3))
    when 'KnowbaseItem'
      raw_create(type, common.except('entities_id').merge('answer' => 'Synthetic knowledge',
        '_visibility' => { '_type' => 'Entity', 'entities_id' => 0, 'is_recursive' => 0 }))
    when 'Document'
      response = @fixture_client.upload_document(common, bytes: "SYNTHETIC LINK FIXTURE\n", filename: "fixture_#{SecureRandom.hex(8)}.txt", content_type: 'text/plain')
      JrcServiceDesk::Input.id(response.fetch('id'))
    when 'ITILCategory', 'TicketTemplate'
      raw_create(type, common.merge('is_recursive' => 1))
    else
      raise "Unsupported synthetic fixture type #{type}"
    end
  end

  def operation_attributes(operation)
    family, verb = operation.split('.')
    return {} if verb == 'delete' || %w[plan pause resume close reopen restore].include?(verb)
    return { 'priority' => 5 } if verb == 'priority'
    return { 'slas_id_ttr' => @fixtures.fetch('intake').fetch('sla_id') } if operation == 'ticket.sla'
    return { '_users_id_assign' => @fixtures.fetch('technical_user_id'), '_groups_id_assign' => @fixtures.fetch('catalogues').fetch('group') } if verb == 'assign'
    return { 'entities_id' => @fixtures.fetch('entities').fetch('support') } if verb == 'transfer'
    return { 'content' => 'Synthetic confirmed solution', 'solutiontypes_id' => @fixtures.fetch('catalogues').fetch('solution_type') } if verb == 'solve'
    if family.end_with?('validation')
      return verb == 'request' ? { 'users_id_validate' => @fixtures.fetch('technical_user_id'), 'comment_submission' => 'Synthetic validation request' } :
        { 'status' => 3, 'comment_validation' => 'Synthetic approved validation' }
    end
    if family.start_with?('template_')
      return { 'num' => { 'template_mandatory' => 1, 'template_hidden' => 21, 'template_predefined' => 14 }.fetch(family) }
        .tap { |values| values['value'] = '1' if family == 'template_predefined' }
    end
    case family
    when 'ticket'
      { 'name' => "Synthetic #{operation}", 'content' => 'Synthetic ticket content', 'type' => 1, 'urgency' => 3, 'impact' => 3 }
    when 'problem', 'change'
      { 'name' => "Synthetic #{operation}", 'content' => 'Synthetic related content', 'urgency' => 3, 'impact' => 3 }
    when 'knowledge'
      { 'name' => "Synthetic #{operation}", 'answer' => 'Synthetic knowledge answer', 'is_faq' => 0 }
    when 'category', 'template'
      { 'name' => "Synthetic #{operation}", 'comment' => 'Synthetic catalogue' }
    when /followup\z/
      { 'content' => 'Synthetic private followup', 'is_private' => 1 }
    when /task\z/
      { 'content' => 'Synthetic planned task', 'is_private' => 1, 'actiontime' => 600, 'state' => 1,
        'users_id_tech' => @fixtures.fetch('technical_user_id'), 'groups_id_tech' => @fixtures.fetch('catalogues').fetch('group'),
        'taskcategories_id' => @fixtures.fetch('catalogues').fetch('task_category'),
        'begin' => 1.hour.from_now.strftime('%Y-%m-%d %H:%M:%S'), 'end' => 2.hours.from_now.strftime('%Y-%m-%d %H:%M:%S') }
    when /actor\z/
      { 'users_id' => @fixtures.fetch('technical_user_id'), 'type' => 2 }
    when /group\z/
      { 'groups_id' => @fixtures.fetch('catalogues').fetch('group'), 'type' => 2 }
    when 'supplier'
      { 'suppliers_id' => @fixtures.fetch('catalogues').fetch('supplier'), 'type' => 2 }
    when 'asset'
      { 'itemtype' => 'Computer', 'items_id' => @fixtures.fetch('catalogues').fetch('computer') }
    when 'problem_link'
      { 'problems_id' => fixture_object('Problem') }
    when 'change_link'
      { 'changes_id' => fixture_object('Change') }
    when 'knowledge_link'
      { 'knowbaseitems_id' => fixture_object('KnowbaseItem') }
    when 'document_link'
      { 'documents_id' => fixture_object('Document') }
    else
      raise "Missing laboratory input for #{operation}"
    end
  end

  def fixture_target(operation, descriptor, parent)
    if parent
      family = operation.split('.').first
      input = operation_attributes("#{family}.#{family.end_with?('validation') ? 'request' : 'create'}")
      input[descriptor.fetch(:parent_field)] = parent
      input.merge!(descriptor[:defaults])
      return raw_create(descriptor[:type], input)
    end
    id = fixture_object(descriptor[:type])
    verb = operation.split('.').last
    if %w[close reopen].include?(verb)
      raw_create('ITILSolution', 'itemtype' => descriptor[:type], 'items_id' => id, 'content' => 'Synthetic fixture solution')
      @fixture_client.update_item(descriptor[:type], id, 'status' => 6) if verb == 'reopen'
    elsif verb == 'resume'
      @fixture_client.update_item(descriptor[:type], id, 'status' => 4)
    elsif verb == 'restore'
      @fixture_client.delete_item(descriptor[:type], id)
    end
    id
  end

  def verify_semantics(client, operation, receipt)
    expected_status = { 'ticket.plan' => 3, 'ticket.pause' => 4, 'ticket.resume' => 2, 'ticket.close' => 6, 'ticket.reopen' => 2,
      'problem.pause' => 4, 'problem.resume' => 2, 'problem.close' => 6, 'problem.reopen' => 2,
      'change.pause' => 4, 'change.resume' => 9, 'change.close' => 6, 'change.reopen' => 9 }
    return unless expected_status.key?(operation) || operation.end_with?('.priority', '.restore', '.transfer')

    row = client.get("#{receipt.fetch(:itemtype)}/#{receipt.fetch(:remote_id)}")
    assert_equal expected_status.fetch(operation), row.fetch('status').to_i if expected_status.key?(operation)
    assert_equal 5, row.fetch('priority').to_i if operation.end_with?('.priority')
    assert_equal 0, row.fetch('is_deleted').to_i if operation.end_with?('.restore')
    assert_equal @fixtures.fetch('entities').fetch('support'), row.fetch('entities_id').to_i if operation.end_with?('.transfer')
  end
end

require_relative 'template_application'
require_relative 'intake_application'

Minitest.after_run do
  missing = GlpiLabEvidence::REQUIRED - GlpiLabEvidence::RESULTS.keys
  evidence = { version: GlpiLabEvidence::FIXTURES.fetch('version'), source_sha: ENV.fetch('GITHUB_SHA', 'local-unpublished'), customer_requests: 0, synthetic_only: true,
    required_operations: GlpiLabEvidence::REQUIRED.size, operations: GlpiLabEvidence::RESULTS,
    untested_operations: missing, checks: GlpiLabEvidence::CHECKS, observations: GlpiLabEvidence::OBSERVATIONS, transport_requests: GlpiLabTransport::COUNTS,
    item_mutations: GlpiLabTransport::ITEM_MUTATIONS, session_control_posts: GlpiLabTransport::SESSION_CONTROL_POSTS,
    actual_jrc_components: %w[Client TicketQuery ResourceQuery SyncTickets Overview Execute Documents Export TicketForm TicketCreationPolicy] }
  File.write(File.expand_path('.runtime/laboratory-results.json', __dir__), JSON.pretty_generate(evidence))
  puts JSON.generate(version: evidence[:version], required_operations: evidence[:required_operations],
    recorded_operations: evidence[:operations].size, untested: missing.size, customer_requests: 0, observations: evidence[:observations])
  exit 1 unless missing.empty?
end
