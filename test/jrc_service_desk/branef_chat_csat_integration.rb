# frozen_string_literal: true

require_relative 'branef_resolution_integration'

class BranefChatCsatIntegrationTest < BranefResolutionIntegrationTest
  def test_independent_weighted_chat_review_only_for_the_identified_agent
    previous = ENV['BRANEF_GLPI_RESPONSE_RUBRIC_ACCOUNT_ID']
    ENV['BRANEF_GLPI_RESPONSE_RUBRIC_ACCOUNT_ID'] = @account.id.to_s
    incoming('Preciso de ajuda')
    write_message(:outgoing, @user, 'Vou verificar o chamado')
    messages = @conversation.messages.where(private: false, message_type: %i[incoming outgoing]).order(:id).to_a
    response = messages.last
    evaluator = JrcAi::ConversationSentiment
    access = Struct.new(:account).new(@account)
    fixture = lambda do |_access, _conversation, rows, rubric:|
      assert_equal %w[customer operator], rows.pluck(:role)
      score = JrcServiceDesk::Glpi::ResponseQuality::WEIGHTS.transform_values do
        { 'percent' => 100, 'message_id' => response.id, 'observation' => 'ok' }
      end
      { 'report' => { 'customer_sentiment' => 'negative', 'evidence' => [], 'response_quality' => rubric && score } }
    end
    evaluator.stub(:infer, fixture) do
      incomplete = evaluator.review_dialogue(access, @conversation, [response], operator_id: @user.id)
      assert_equal 'insufficient_dialogue', incomplete[:quality_scope]
      assert_nil incomplete[:quality]
      result = evaluator.review_dialogue(access, @conversation, messages, operator_id: @user.id)
      assert_equal 100, result.dig(:quality, :score)
      assert_equal 'negative', result[:sentiment]
      assert_nil evaluator.review_dialogue(access, @conversation, messages, operator_id: -1)[:quality]
      ENV.delete('BRANEF_GLPI_RESPONSE_RUBRIC_ACCOUNT_ID')
      assert_nil evaluator.review_dialogue(access, @conversation, messages, operator_id: @user.id)[:quality]
    end
  ensure
    ENV['BRANEF_GLPI_RESPONSE_RUBRIC_ACCOUNT_ID'] = previous
  end

  def test_dialogue_rubric_validates_operator_evidence_and_never_fills_missing_points
    rubric = JrcServiceDesk::Glpi::ResponseQuality
    rows = [{ id: 1, role: 'operator' }, { id: 2, role: 'customer' }]
    raw = rubric::WEIGHTS.transform_values { { 'percent' => 100, 'message_id' => 1, 'observation' => 'ok' } }
    expected = rubric.evaluate(raw, rows, dialogue: true)
    assert_equal 60, expected[:points]
    assert_equal 100, expected[:score]
    raw['writing']['percent'] = 50
    assert_equal 92, rubric.evaluate(raw, rows, dialogue: true)[:score]
    raw['writing']['message_id'] = 2
    assert_raises(JrcNico::RuntimeClient::Error) { rubric.evaluate(raw, rows, dialogue: true) }
    raw['writing'].merge!('percent' => nil, 'message_id' => nil)
    assert_nil rubric.evaluate(raw, rows, dialogue: true)[:score]
  end

  def test_review_claim_cannot_be_taken_twice_or_replaced_by_a_stale_worker
    job = JrcServiceDesk::BranefReviewJob.new
    key = JrcServiceDesk::BranefReviewJob.cache_key_for([SecureRandom.uuid])
    Redis::Alfred.set(key, 'queued', nx: true, ex: 60)
    assert job.send(:transition, key, 'queued', 'running')
    refute job.send(:transition, key, 'queued', 'running')
    assert job.send(:transition, key, 'running', 'done')
    refute job.send(:transition, key, 'running', 'failed')
    assert_equal 'done', Redis::Alfred.get(key)
  ensure
    Redis::Alfred.delete(key) if key
  end

  def teardown
    ENV.delete('BRANEF_CSAT_CHAT_SCOPE')
    super
  end

  def test_customer_rates_in_chat_without_a_new_attendance_and_native_csat_keeps_the_protocol
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
    incoming('Synthetic attended request')
    @conversation.update!(status: :open, assignee: @user)
    attendance = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic request', intent: 'resolve'
    )
    invitation = write_message(:template, nil, 'Como você classifica esse atendimento?', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
                            .merge(CsatSurveys::ChatReply.invitation_attributes(@conversation)))
    assert_includes invitation.webhook_content, '5 - Excelente'
    assert_includes invitation.webhook_content, '1 - Ruim'
    refute_includes invitation.webhook_content, '/survey/responses/'
    reply = incoming('5')
    assert CsatSurveys::ChatReply.captured?(reply)
    assert @conversation.reload.resolved?
    assert_empty @conversation.branef_attendances.open
    response = CsatSurveyResponse.find_by!(message: invitation)
    assert_equal 5, response.rating
    assert_equal @user.id, response.assigned_agent_id
    assert_equal attendance.protocol, response.message.content_attributes['branef_protocol']
    dashboard = JrcServiceDesk::Glpi::BranefDashboard.allocate
    dashboard.instance_variable_set(:@account, @account)
    assert_equal({ attendance.id => response }, dashboard.send(:responses, [attendance]))
    fields = dashboard.send(:attendance_fields, attendance, response)
    assert_equal attendance.account_user.id, fields[:agent_id]
    assert_equal 5, fields[:rating]
    assert_equal 'chat', fields[:csat_source]
    refute fields[:agent_conflict]
    other = response.dup
    other.message = invitation
    other.assigned_agent_id = -1
    assert dashboard.send(:attendance_fields, attendance, other)[:agent_conflict]
    another_cycle = attendance.dup
    another_cycle.id = attendance.id + 1
    assert_empty dashboard.send(:responses, [another_cycle])
    CsatSurveys::ChatReply.new(reply).capture!
    assert_equal 1, CsatSurveyResponse.where(message: invitation).count
    invitation.reload.update!(content_attributes: invitation.content_attributes.except('branef_csat_chat'))
    survey = dashboard.send(:responses, [attendance]).fetch(attendance.id)
    assert_equal 'survey', dashboard.send(:attendance_fields, attendance, survey)[:csat_source]
    invitation.update!(content_attributes: invitation.content_attributes.except('branef_protocol'))
    assert_empty dashboard.send(:responses, [attendance])
  end

  def test_bot_preserves_protocols_without_ticket_or_visibility_into_the_glpi_group
    report = { items: [{ ticket: 10 }, { ticket: nil }, { ticket: 12 }, { ticket: 13 }] }
    scope = Object.new
    scope.define_singleton_method(:where) do |remote_id:|
      raise unless remote_id == [10, 12, 13]

      self
    end
    scope.define_singleton_method(:pluck) { |*| [[10, { 'group' => ['Suporte N3'] }], [13, {}]] }
    data = Struct.new(:scope, :coverage).new(scope, { collected_at: '2026-12-22', state: 'complete' })
    overview = Object.new
    overview.define_singleton_method(:selection) { |**| data }
    source = JrcServiceDesk::Glpi::BranefDashboard.allocate
    JrcServiceDesk::Glpi::BranefBotReport.stub(:new, ->(_) { Struct.new(:call).new(report) }) do
      JrcServiceDesk::Glpi::Overview.stub(:new, overview) do
        result = source.bot_report
        assert_equal 'complete', result.fetch(:state)
        rows = result.fetch(:items)
        assert_equal [['Suporte N3'], nil, nil, []], rows.pluck(:queues)
        assert_equal [true, nil, false, true], rows.pluck(:indexed)
      end
    end
  end

  def test_panel_uses_glpi_solution_time_and_not_last_modification
    dashboard = JrcServiceDesk::Glpi::BranefDashboard.allocate
    dashboard.instance_variable_set(:@zone, Time.find_zone!('America/Sao_Paulo'))
    dashboard.instance_variable_set(:@names, {})
    row = { 'status' => 6, 'date' => '2026-12-10 10:00:00', 'solvedate' => '2026-12-11 10:00:00',
            'time_to_resolve' => '2026-12-11 10:00:00', 'date_mod' => '2026-12-14 10:00:00' }
    ticket = Struct.new(:remote_id, :entity_id, :payload).new(10, 1, row)
    summary = dashboard.send(:project, ticket)
    assert_equal 1, summary[:days]
    assert_equal true, summary[:on_time]
    row['opened_at'] = row.delete('date')
    row['solution_deadline'] = row.delete('time_to_resolve')
    row['solution_exceeded'] = '1'
    assert dashboard.send(:project, ticket)[:exceeded]
    assert_equal '2026-12-10', dashboard.send(:project, ticket)[:day]
    assert dashboard.send(:project, ticket)[:on_time]
    dashboard.instance_variable_set(:@names, { 1 => 'Ana', 2 => 'João' })
    row['assigned_user_ids'] = [1, 2]
    assert_equal ['Ana', 'João'], dashboard.send(:project, ticket)[:technicians]
    row.delete('solvedate')
    assert_nil dashboard.send(:project, ticket)[:on_time]
  end

  def test_a_new_support_request_is_not_consumed_as_a_survey_answer
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
    incoming('Synthetic earlier request')
    @conversation.update!(status: :open)
    JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic earlier', intent: 'resolve'
    )
    invitation = write_message(:template, nil, 'Synthetic survey', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
                            .merge(CsatSurveys::ChatReply.invitation_attributes(@conversation)))
    reply = incoming('Oi, preciso de outra ajuda')
    refute CsatSurveys::ChatReply.captured?(reply)
    assert_nil invitation.csat_survey_response
    assert_equal reply.id, @conversation.branef_attendances.open.sole.first_message_id
  end

  def test_scope_and_expiration_preserve_the_existing_link_survey
    ENV.delete('BRANEF_CSAT_CHAT_SCOPE')
    incoming('Synthetic unselected request')
    invitation = write_message(:template, nil, 'Synthetic survey', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation))
    assert_includes invitation.webhook_content, '/survey/responses/'
    assert_empty CsatSurveys::ChatReply.invitation_attributes(@conversation)
  end

  def test_an_expired_invitation_does_not_take_a_new_message_as_a_score
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
    incoming('Synthetic expired attendance')
    @conversation.update!(status: :open)
    JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).submit(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Synthetic expired', intent: 'resolve'
    )
    invitation = write_message(:template, nil, 'Synthetic expired survey', content_type: :input_csat,
      content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation).merge(
        'branef_csat_chat' => true, 'branef_csat_expires_at' => 1.second.ago.iso8601))
    reply = incoming('4')
    refute CsatSurveys::ChatReply.captured?(reply)
    assert_nil invitation.csat_survey_response
    assert_equal reply.id, @conversation.branef_attendances.open.sole.first_message_id
  end

  def test_the_native_score_is_appended_once_to_the_same_glpi_ticket
    ENV['BRANEF_CSAT_CHAT_SCOPE'] = "#{@account.id}/#{@inbox.id}/#{@conversation.contact_id}"
    incoming('Synthetic scored attendance')
    @conversation.update!(status: :open, assignee: @user)
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      attendance = close_and_deliver(route_index: 0, subject: 'Synthetic scored request')
      invitation = write_message(:template, nil, 'Synthetic survey', content_type: :input_csat,
        content_attributes: JrcServiceDesk::BranefAttendance.survey_attributes(@conversation)
                              .merge(CsatSurveys::ChatReply.invitation_attributes(@conversation)))
      incoming('5')
      response = CsatSurveyResponse.find_by!(message: invitation)
      2.times { CsatSurveys::ChatSyncJob.perform_now(response.id) }
      followups = @remote.writes.select { |verb, type, *| verb == :post && type == 'ITILFollowup' }
      assert_equal 1, ticket_creations.size
      assert_equal 1, followups.size
      assert_includes followups.last.last.fetch('content'), attendance.protocol
      assert_includes followups.last.last.fetch('content'), '5/5'
      assert_equal 5, @remote.rows.fetch("Ticket/#{attendance.remote_id}")['status']
    end
  end
end
