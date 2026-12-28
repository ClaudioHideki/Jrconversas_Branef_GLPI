# frozen_string_literal: true

require_relative 'intake_delivery_test_helper'
require 'active_support/testing/time_helpers'

class BranefResolutionIntegrationTest < IntakeDeliveryTest
  include ActiveSupport::Testing::TimeHelpers
  def setup
    super
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = @account.id.to_s
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = @inbox.id.to_s
    @configuration.update!(current: false)
    mappings = @delivery_configuration.mappings.deep_dup
    mappings.fetch('routes').first.merge!('creation_attributes' => true, 'request_type_id' => 8)
    @delivery_configuration = JrcServiceDesk::IntakeConfiguration.create!(
      account: @account, inbox: @inbox, created_by_account_user: @member, revision: 3, catalogue: @catalogue,
      current: true, enabled: true, remote_writes_enabled: true, mode: 'on_qualification', mappings: mappings
    )
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'WhatsApp' }
  end

  def teardown
    ENV.delete('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID')
    ENV.delete('BRANEF_GLPI_RESOLUTION_INBOX_IDS')
    super
  end

  def test_direct_attendance_creates_one_ticket_and_the_next_entry_gets_a_new_protocol
    first = incoming('Preciso emitir um talonário.')
    incoming('Posso enviar mais informações.')
    write_message(:outgoing, @user, 'A emissão foi corrigida.')
    write_message(:outgoing, @user, 'Nota interna que não pode sair.', private: true)
    assert_equal 1, @conversation.branef_attendances.count

    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Emissão de talonário', solution: 'Emissão corrigida.')
      assert_equal first.id, attendance.first_message_id
      assert_equal 'confirmed', attendance.state, attendance.error_code
      assert_equal 1, ticket_creations.size
      row = @remote.rows.fetch("Ticket/#{attendance.remote_id}")
      assert_includes row.fetch('name'), "[#{attendance.protocol}] Emissão de talonário"
      assert_equal 10, row.fetch('itilcategories_id')
      assert_equal 20, row.fetch('_groups_id_assign')
      assert_equal 30, row.fetch('slas_id_ttr')
      assert_equal 5, row.fetch('status')
      assert_includes row.fetch('content'), 'Emissão corrigida.'
      assert @remote.writes.any? { |_, type, *| type == 'ITILSolution' }
      assert_includes row.fetch('content'), 'A emissão foi corrigida.'
      refute_includes row.fetch('content'), 'Nota interna'
      assert_equal 1, @conversation.branef_attendances.where(state: 'confirmed').count
      incoming('Novo atendimento após resolver.')
      refute_equal attendance.protocol, @conversation.branef_attendances.open.first.protocol
    end
  end

  def test_reopened_confirmed_ticket_can_finish_without_a_second_delivery_or_survey
    incoming('Pedido de teste')
    write_message(:outgoing, @user, 'Resolvido.')
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      finished = close_and_deliver(route_index: 0, subject: 'Resolvido')
      @conversation.update!(status: :open)
      request = JrcServiceDesk::BranefResolution::Request.new(@conversation, finished.account_user)
      assert_equal true, request.preview[:finish_reopened]
      assert_equal finished.remote_id, request.preview[:remote_id]
      before = finished.attributes
      writes = @remote.writes.size
      assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(intent: 'finish_reopened', protocol: 'stale') }
      assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(intent: 'plan', protocol: finished.protocol) }
      assert @conversation.reload.open?
      2.times { assert_equal finished.id, request.submit(intent: 'finish_reopened', protocol: finished.protocol).id }
      assert @conversation.reload.resolved?
      assert_equal before, finished.reload.attributes
      assert_equal writes, @remote.writes.size
      assert_equal 1, @conversation.branef_attendances.count
      event = Struct.new(:data).new({ conversation: @conversation, branef_reclosure: true })
      JrcRelationship::SurveyClosureJob.stub(:perform_later, ->(*) { flunk 'repeated survey' }) do
        CsatSurveyService.stub(:new, ->(*) { flunk 'repeated CSAT' }) { CsatSurveyListener.instance.conversation_status_changed(event) }
      end
      incoming('Nova pergunta')
      assert_raises(JrcServiceDesk::BranefResolution::Invalid) { request.submit(intent: 'finish_reopened', protocol: finished.protocol) }
      assert @conversation.branef_attendances.open.exists?
    end
  end

  def test_ura_reuses_the_confirmed_remote_ticket_and_adds_history_once
    incoming('Escolhi suporte no menu da URA.')
    args = @arguments.merge('configuration_id' => @delivery_configuration.id, 'configuration_revision' => @delivery_configuration.revision,
                            'episode_key' => SecureRandom.uuid)
    intake = JrcServiceDesk::Intake::Submission.new.call(authority: @authority, conversation: @conversation, arguments: args)
    @demand = JrcServiceDesk::IntakeDemand.find(intake.fetch(:id))

    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      delivery = JrcServiceDesk::Intake::Delivery.new.call(demand_id: @demand.id)
      assert_equal 'confirmed', delivery[:state], delivery.inspect
      @conversation.update!(status: :open)
      write_message(:outgoing, @user, 'Orientação registrada pelo atendente.')
      attendance = close_and_deliver
      assert_equal 'confirmed', attendance.state, attendance.error_code
      assert_equal @demand.reload.remote_id, attendance.remote_id
      assert_equal 5, @remote.rows.fetch("Ticket/#{attendance.remote_id}").fetch('status')
      assert_equal 1, ticket_creations.size
      followups = @remote.writes.select { |verb, type, _id, _input| verb == :post && type == 'ITILFollowup' }
      assert_equal 1, followups.size
      assert_includes followups.first.last.fetch('content'), 'Orientação registrada pelo atendente.'
    end
  end

  def test_uncertain_creation_stays_linkable_by_protocol_without_a_second_post
    incoming('Solicitação de teste.')
    @remote.fail_after_create = true

    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Solicitação de teste')
      assert_equal 'needs_attention', attendance.state
      assert_equal 1, ticket_creations.size
      assert_includes @remote.rows.fetch('Ticket/501').fetch('name'), attendance.protocol
    end
  end

  def test_human_takes_over_after_timeout_was_rejected_before_any_glpi_write
    incoming('Preciso de ajuda.')
    timeout = @demand.dup
    timeout.update!(episode_key: SecureRandom.uuid, source_context: @captured_context.merge('ura_inactivity' => true),
                    state: 'rejected', error_code: 'intake_not_authorized')
    @conversation.update!(status: :open, assignee_id: @user.id)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Ajuda no acesso')
      assert_equal 'confirmed', attendance.state, attendance.error_code
      assert_equal 1, ticket_creations.size
      assert_equal 5, @remote.rows.fetch("Ticket/#{attendance.remote_id}").fetch('status')
    end
  end

  def test_unselected_inbox_keeps_the_normal_conversation_path
    ENV.delete('BRANEF_GLPI_RESOLUTION_INBOX_IDS')
    incoming('Mensagem fora da configuração de encerramento.')
    assert_empty @conversation.branef_attendances

    http = ActionDispatch::Integration::Session.new(Rails.application)
    http.get(resolution_path, headers: { 'api_access_token' => @access_token.token }, as: :json)
    assert_equal({ 'enabled' => false }, JSON.parse(http.response.body))
  end

  def test_selected_row_advertises_resolution_and_detail_returns_the_attendance_protocol
    incoming('Synthetic attendance for the selected row.')
    @conversation.update!(status: :open)
    path = "/api/v1/accounts/#{@account.id}/conversations"
    http = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'api_access_token' => @access_token.token }
    http.get(path, params: { status: 'open', assignee_type: 'all' }, headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    row = JSON.parse(http.response.body).fetch('data').fetch('payload').find { |item| item.fetch('id') == @conversation.display_id }
    assert_equal true, row.fetch('branef_resolution_enabled')
    http.get("#{path}/#{@conversation.display_id}", headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    assert_equal @conversation.branef_attendances.open.sole.protocol, JSON.parse(http.response.body).dig('branef_resolution', 'protocol')
    current = @conversation.branef_attendances.open.sole
    JrcServiceDesk::Glpi::LinkedReferences.stub(:new, -> { flunk 'live GLPI lookup on the broker attendance path' }) do
      http.get("#{path}/#{@conversation.display_id}", params: { jrc_view: 'attendance' }, headers: headers, as: :json)
      assert_equal 200, http.response.status, http.response.body
      compact = JSON.parse(http.response.body)
      assert_equal current.protocol, compact.dig('branef_resolution', 'protocol')
      assert_equal 'open', compact.dig('branef_resolution', 'state')
      assert_equal true, compact.dig('branef_resolution', 'enabled')
      assert compact.fetch('branef_resolution').key?('menu_reentry')
      assert_equal @conversation.contact_id, compact.dig('meta', 'sender', 'id')
      refute compact.key?('glpi_references')
      refute compact.fetch('branef_resolution').key?('history')
    end
    http.get("#{path}/#{@conversation.display_id}", headers: headers, as: :json)
    assert JSON.parse(http.response.body).key?('glpi_references')
    assert_equal [{ 'protocol' => current.protocol, 'closed' => false }],
                 JSON.parse(http.response.body).dig('branef_resolution', 'history')
    current.update!(remote_id: 123, state: 'closed', closed_at: Time.current)
    http.get("#{path}/#{@conversation.display_id}", headers: headers, as: :json)
    assert_equal [{ 'protocol' => current.protocol, 'closed' => true }],
                 JSON.parse(http.response.body).dig('branef_resolution', 'history')
    ENV.delete('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID')
    http.get(path, params: { status: 'open', assignee_type: 'all' }, headers: headers, as: :json)
    row = JSON.parse(http.response.body).fetch('data').fetch('payload').find { |item| item.fetch('id') == @conversation.display_id }
    assert_equal false, row.fetch('branef_resolution_enabled')
  end

  def test_protocol_history_reads_only_the_selected_public_cycle
    first = incoming('First issue')
    write_message(:outgoing, @user, 'Internal', private: true)
    last = write_message(:outgoing, @user, 'Public reply')
    cycle = @conversation.branef_attendances.open.sole
    cycle.update!(closed_at: Time.current, state: 'closed', error_code: 'write_not_confirmed', last_message_id: last.id)
    incoming('Another request')
    path = "/api/v1/accounts/#{@account.id}/conversations/#{@conversation.display_id}/branef_protocol"
    http = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'api_access_token' => @access_token.token }
    http.get(path, params: { protocol: cycle.protocol }, headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    data = JSON.parse(http.response.body)
    assert_equal 'unconfirmed', data.fetch('outcome')
    assert_equal [first.id, last.id], data.fetch('messages').pluck('id')
    assert_equal ['First issue', 'Public reply'], data.fetch('messages').pluck('text')
    http.get(path, params: { protocol: "JRC-999999-#{first.id}" }, headers: headers, as: :json)
    assert_equal 404, http.response.status
    ENV.delete('BRANEF_GLPI_RESOLUTION_INBOX_IDS')
    http.get(path, params: { protocol: cycle.protocol }, headers: headers, as: :json)
    assert_equal 404, http.response.status
  end

  def test_protocol_history_continues_after_25_and_rechecks_remote_entity
    27.times do |i|
      id = i + 501
      @remote.rows["Ticket/#{id}"] = { 'id' => id, 'entities_id' => i == 26 ? 999 : 0 }
      ref = JrcServiceDesk::GlpiReference.create!(account: @account, glpi_connection: @connection, unit: @unit,
                                                  itemtype: 'Ticket', remote_id: id, entity_id: 0)
      JrcServiceDesk::GlpiReferenceLink.create!(account: @account, unit: @unit, glpi_reference: ref, conversation: @conversation, account_user: @member)
      next if i < 25

      message = incoming('Public question')
      @conversation.branef_attendances.open.sole.update!(state: 'confirmed', closed_at: Time.current, remote_id: id, last_message_id: message.id)
    end
    path = "/api/v1/accounts/#{@account.id}/conversations/#{@conversation.display_id}"
    http = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'api_access_token' => @access_token.token }
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      http.get(path, headers: headers, as: :json)
      data = JSON.parse(http.response.body)
      assert_equal 25, data.dig('glpi_references', 'items').length
      cursor = data.dig('branef_resolution', 'next_link_id')
      refute_nil cursor
      http.get("#{path}/branef_protocol_links", params: { after: cursor }, headers: headers, as: :json)
      assert_equal 200, http.response.status
      page = JSON.parse(http.response.body)
      assert_equal({ @conversation.branef_attendances.find_by!(remote_id: 526).protocol => 526 }, page.fetch('tickets'))
      assert_nil page['next_link_id']
      assert_empty @remote.writes
    end
  end

  def test_generic_toggle_preserves_open_attendance_until_canonical_resolution
    incoming('Synthetic attendance for the selected row.')
    @conversation.update!(status: :open)
    path = "/api/v1/accounts/#{@account.id}/conversations"
    http = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'api_access_token' => @access_token.token }
    [{ status: 'resolved' }, {}].each do |params|
      http.post("#{path}/#{@conversation.display_id}/toggle_status", params: params, headers: headers, as: :json)
      assert_equal 422, http.response.status, http.response.body
      assert_equal 'branef_resolution_required', JSON.parse(http.response.body).fetch('error')
      assert @conversation.reload.open?
      assert_nil @conversation.branef_attendances.open.sole.closed_at
    end
    ENV.delete('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID')
    http.post("#{path}/#{@conversation.display_id}/toggle_status", params: { status: 'resolved' }, headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    assert @conversation.reload.resolved?
  end

  def test_whatsapp_tabulation_cannot_close_an_attendance_requiring_the_branef_resolver
    @account.enable_features!('jrc_contact_center')
    channel = Channel::TwilioSms.create!(account: @account, medium: :whatsapp, account_sid: SecureRandom.uuid,
                                         auth_token: 'synthetic', messaging_service_sid: SecureRandom.uuid)
    @inbox.update!(channel: channel)
    @conversation.update!(status: :open, assignee: @user)
    manager = JrcContactCenter::QualificationManager.new(account: @account, member: @member)
    error = assert_raises(JrcContactCenter::OperationError) { manager.start!(conversation: @conversation) }
    assert_equal 'branef_resolution_required', error.message
    assert_empty JrcContactCenter::Qualification.where(conversation: @conversation)
    # A qualification already pending when the inbox was enabled must also preserve the open attendance.
    pending = JrcContactCenter::Qualification.create!(account: @account, conversation: @conversation, account_user: @member,
                                                      channel: 'whatsapp', started_at: Time.current, acw_limit_seconds: 180)
    error = assert_raises(JrcContactCenter::OperationError) { manager.complete!(pending, reason_code: 'support', outcome_code: 'done') }
    assert_equal 'branef_resolution_required', error.message
    assert @conversation.reload.open?
    assert_nil pending.reload.completed_at
  end

  def test_retired_choices_do_not_exclude_active_systems
    catalogue = JrcServiceDesk::BranefCatalogue
    assert catalogue.retired?('completename' => 'SUPORTE > pgls > SALVADOR')
    assert catalogue.retired?('name' => 'PGSL')
    refute catalogue.retired?('name' => 'SIVISA+')
    refute catalogue.retired?('name' => 'PGCP')
  end

  def test_route_preview_reads_entity_scope_once_for_the_whole_matrix
    access = JrcServiceDesk::Glpi::Access.new(account: @account, user: @user, account_user: @member)
    route = @delivery_configuration.mappings.fetch('routes').first
    routes = Array.new(555, route)
    routes[1] = route.merge('entity_id' => 999_999)
    routes[2] = route.merge('system' => 'pgls')
    routes[3] = route.merge('system' => 'PGSL')
    scope = Minitest::Mock.new
    scope.expect(:call, [route.fetch('entity_id').to_i])
    mapping_reads = 0
    original_mappings = access.method(:mappings)
    measured_mappings = -> { mapping_reads += 1; original_mappings.call }
    JrcServiceDesk::Glpi::Access.stub(:new, access) do
      request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
      access.stub(:entity_ids, -> { scope.call }) do
        access.stub(:mappings, measured_mappings) do
          @delivery_configuration.stub(:mappings, { 'routes' => routes }) do
            choices = request.send(:choices, @delivery_configuration, nil)
            assert_equal [0, *(4...555)], choices.pluck(:index)
          end
        end
      end
    end
    scope.verify
    assert_operator mapping_reads, :<=, 2, 'Authorization work must depend on entities, not the number of category routes'
  end

  def test_reentered_attendance_receives_one_survey_without_replacing_the_previous_one
    previous = write_message(:template, nil, 'Previous attendance survey', content_type: :input_csat)
    incoming('New attendance requesting support.')
    @inbox.update!(csat_survey_enabled: true)

    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Synthetic support request')
      assert_equal 'confirmed', attendance.state
      2.times { CsatSurveyService.new(conversation: @conversation.reload).perform }
      surveys = @conversation.messages.where(content_type: :input_csat).order(:id)
      assert_equal 2, surveys.count
      assert_equal previous.id, surveys.first.id
      assert_operator surveys.last.id, :>, attendance.first_message_id
      assert_equal attendance.protocol, surveys.last.content_attributes['branef_protocol']
      assert_includes MessageContentPresenter.new(surveys.last).webhook_content, "/survey/responses/#{@conversation.uuid}--#{surveys.last.id}"
      http = ActionDispatch::Integration::Session.new(Rails.application)
      http.get "/public/api/v1/csat_survey/#{@conversation.uuid}--#{surveys.last.id}"
      assert_equal 200, http.response.status, http.response.body
      assert_equal surveys.last.id, JSON.parse(http.response.body).fetch('id')
      http.get "/public/api/v1/csat_survey/#{@conversation.uuid}"
      assert_equal 200, http.response.status, http.response.body
      assert_equal previous.id, JSON.parse(http.response.body).fetch('id')
    end
  end

  def test_unselected_inbox_keeps_one_survey_per_conversation
    previous = write_message(:template, nil, 'Previous survey', content_type: :input_csat)
    ENV.delete('BRANEF_GLPI_RESOLUTION_INBOX_IDS')
    @inbox.update!(csat_survey_enabled: true)
    @conversation.update!(status: :resolved)
    CsatSurveyService.new(conversation: @conversation.reload).perform
    assert_equal [previous.id], @conversation.messages.where(content_type: :input_csat).pluck(:id)
  end
  def test_previous_attendance_delivery_after_reentry_does_not_capture_the_new_protocol
    incoming('First synthetic attendance.')
    first = JrcServiceDesk::BranefResolution::Request.new(@conversation.reload, @member).close(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'First request'
    )
    travel 1.second do
      @conversation.update!(status: :open)
      incoming('Second synthetic attendance.')
      second = @conversation.branef_attendances.open.sole
      JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
        JrcServiceDesk::BranefResolutionJob.perform_now(first.id)
        assert_equal 'confirmed', first.reload.state
        JrcServiceDesk::BranefResolution::Request.new(@conversation.reload, @member).close(
          configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Second request'
        )
        2.times { JrcServiceDesk::BranefResolutionJob.perform_now(second.id) }
        assert_equal 'confirmed', second.reload.state, second.error_code
        assert_equal 2, ticket_creations.size
        assert_includes ticket_creations.first.last.fetch('name'), first.protocol
        assert_includes ticket_creations.last.last.fetch('name'), second.protocol
      end
    end
  end
  def test_branef_protocol_search_reads_live_glpi_instead_of_the_stale_projection
    result = { items: [{ 'id' => 501, 'title' => '[JRC-1-2] Synthetic request' }], meta: { total: 1 } }
    query = Object.new
    query.define_singleton_method(:page) { |_client| result }
    factory = lambda do |access, filters|
      assert_equal @account.id, access.context.account.id
      assert_equal 'JRC-1-2', filters['search']
      query
    end
    http = ActionDispatch::Integration::Session.new(Rails.application)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      JrcServiceDesk::Glpi::TicketQuery.stub(:new, factory) do
        JrcServiceDesk::Glpi::Overview.stub(:new, -> { flunk 'A protocol search must not depend on the projection' }) do
          http.get("/api/v1/accounts/#{@account.id}/jrc_service_desk/glpi/tickets", params: { search: 'JRC-1-2' },
                   headers: { 'api_access_token' => @access_token.token, 'X-JRC-GLPI-Connection-Id' => @connection.id.to_s,
                              'X-JRC-GLPI-Connection-Version' => @connection.lock_version.to_s })
        end
      end
    end
    assert_equal 200, http.response.status, http.response.body
    assert_equal 501, JSON.parse(http.response.body).fetch('items').sole.fetch('id')
  end
  private

  def incoming(content)
    write_message(:incoming, @conversation.contact, content)
  end

  def write_message(type, sender, content, **options)
    @conversation.messages.create!(account: @account, inbox: @inbox, sender: sender, message_type: type, content: content, **options)
  end

  def close_and_deliver(**options)
    params = { configuration_id: @delivery_configuration.id }.merge(options)
    http = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'api_access_token' => @access_token.token }
    http.get(resolution_path, headers: headers, as: :json)
    assert_equal 200, http.response.status, http.response.body
    preview = JSON.parse(http.response.body)
    assert preview.fetch('enabled')
    assert_equal @conversation.branef_attendances.open.first.protocol, preview.fetch('protocol')
    2.times do
      http.post(resolution_path, params: params, headers: headers, as: :json)
      assert_equal 200, http.response.status, http.response.body
      assert_equal 'resolved', JSON.parse(http.response.body).fetch('current_status')
    end
    assert @conversation.reload.resolved?
    attendance = @conversation.branef_attendances.where.not(closed_at: nil).sole
    2.times { JrcServiceDesk::BranefResolutionJob.perform_now(attendance.id) }
    attendance.reload
  end

  def resolution_path
    "/api/v1/accounts/#{@account.id}/conversations/#{@conversation.display_id}/branef_resolution"
  end

  def ticket_creations
    @remote.writes.select { |verb, type, _id, _input| verb == :post && type == 'Ticket' }
  end
end
