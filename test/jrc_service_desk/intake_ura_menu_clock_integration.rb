# frozen_string_literal: true

require_relative 'intake_ura_inactivity_integration'
require_relative 'intake_ura_menu_reentry_cases'
require_relative 'intake_ura_menu_assistance_cases'
require_relative 'intake_ura_menu_recovery_cases'
require 'active_support/testing/time_helpers'

class IntakeUraMenuClockIntegrationTest < IntakeUraInactivityIntegrationTest
  include ActiveSupport::Testing::TimeHelpers
  include IntakeUraMenuReentryCases
  include IntakeUraMenuAssistanceCases
  include IntakeUraMenuRecoveryCases
  MENU = 'Escolha uma opção sintética.'

  def setup
    super
    @previous = ENV.to_h.slice('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID', 'BRANEF_GLPI_RESOLUTION_INBOX_IDS', 'BRANEF_URA_MENU_SHA256')
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = @account.id.to_s
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = @inbox.id.to_s
    ENV['BRANEF_URA_MENU_SHA256'] = Digest::SHA256.hexdigest(MENU)
    @http = ActionDispatch::Integration::Session.new(Rails.application)
  end

  def teardown
    %w[BRANEF_GLPI_RESOLUTION_ACCOUNT_ID BRANEF_GLPI_RESOLUTION_INBOX_IDS BRANEF_URA_MENU_SHA256].each { |key| ENV[key] = @previous[key] }
    super
  end

  def mirror(type, content, private_note: false, metadata: {})
    @http.post("/api/v1/accounts/#{@account.id}/conversations/#{@conversation.display_id}/messages",
               params: { message_type: type, content: content, private: private_note,
                         content_attributes: { jrc_broker_message_id: SecureRandom.uuid }.merge(metadata) },
               headers: { 'api_access_token' => @access_token.token }, as: :json)
    assert_equal 200, @http.response.status, @http.response.body
  end

  def begin_menu
    mirror('incoming', 'Entrada sintética')
    mirror('outgoing', 'Olá! Bem-vindo ao atendimento de teste.')
    mirror('outgoing', MENU)
    @conversation.branef_attendances.open.sole
  end

  def test_new_attendance_can_enter_pending_after_the_incoming_mirror
    @conversation.open!
    mirror('incoming', 'Entrada sintética em conversa aberta')
    @conversation.pending!
    mirror('outgoing', 'Saudação do serviço')
    mirror('outgoing', MENU)
    attendance = @conversation.branef_attendances.open.sole
    assert_equal 'armed', attendance.resolution.dig('ura_wait', 'state')
    travel 11.minutes do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      repeat_delivery(inactivity_demands.sole)
      assert_resolved_without_handoff
    end
  end

  def test_human_intervention_before_the_menu_cannot_start_a_new_wait
    mirror('incoming', 'Entrada sintética')
    @conversation.update!(status: :open, assignee_id: @user.id)
    @conversation.update!(status: :pending, assignee_id: nil)
    mirror('outgoing', MENU)
    assert_nil @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'deadline')
  end

  def test_updating_other_attendance_metadata_does_not_schedule_a_second_deadline
    attendance = begin_menu
    attendance.update!(resolution: attendance.resolution.merge('ura_route' => { 'system' => 'synthetic' }))
    assert_equal 1, deadline_jobs(attendance).size
  end

  def test_manual_resolution_retains_the_captured_deadline
    attendance = begin_menu
    deadline = attendance.resolution.fetch('ura_wait').fetch('deadline')
    @configuration.update!(current: false)
    @delivery_configuration.update!(current: true)
    @conversation.update!(status: :open, assignee_id: @user.id)
    JrcServiceDesk::BranefResolution::Request.new(@conversation, @member).close(
      configuration_id: @delivery_configuration.id, route_index: 0, subject: 'Atendimento sintético'
    )
    assert_equal deadline, attendance.reload.resolution.dig('ura_wait', 'deadline')
    JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
    assert_empty inactivity_demands
  end

  def test_local_clock_waits_for_ten_minutes_and_creates_one_confirmed_ticket_with_the_protocol
    attendance = begin_menu
    deadline = scheduled_deadline(attendance)
    travel 9.minutes do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_empty inactivity_demands
    end
    travel_to(deadline, with_usec: true) do
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      assert_confirmed_delivery(attendance, inactivity_demands.sole)
    end
  end

  def test_local_clock_records_missing_category_without_delivery_and_allows_explicit_review
    select_config(configuration_without_category)
    attendance = begin_menu
    travel 11.minutes do
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      assert_waiting_for_category(attendance)
      select_config(@test_config)
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_equal @test_config.id, inactivity_demands.sole.intake_configuration_id
    end
  end

  def test_subsequent_answer_cancels_the_original_wait
    attendance = begin_menu
    mirror('incoming', '1')
    travel 11.minutes do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_equal 'cancelled', attendance.reload.resolution.dig('ura_wait', 'state')
      assert_empty inactivity_demands
    end
  end

  def test_broker_command_cannot_race_the_local_owner
    begin_menu
    travel 11.minutes do
      assert_raises(Pundit::NotAuthorizedError) { admit }
      assert_empty inactivity_demands
    end
  end

  def test_next_menu_rearms_same_attendance_and_old_deadline_cannot_expire_it
    attendance = begin_menu
    original = attendance.resolution.fetch('ura_wait')
    travel 5.minutes do
      mirror('incoming', '2')
      mirror('outgoing', "Em qual município deseja atendimento?\n1 - Maringá\nDigite 0 ou voltar para retornar ao menu anterior.")
      current = attendance.reload.resolution.fetch('ura_wait')
      assert_equal 'armed', current['state']
      assert_equal original['episode_key'], current['episode_key']
      assert_operator Time.iso8601(current['deadline']), :>, Time.iso8601(original['deadline'])
    end
    travel_to(Time.iso8601(original['deadline']), with_usec: true) do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_empty inactivity_demands
    end
    travel_to(Time.iso8601(attendance.reload.resolution.fetch('ura_wait').fetch('deadline')), with_usec: true) do
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      assert_confirmed_delivery(attendance, inactivity_demands.sole)
    end
  end

  def test_faq_closure_records_one_ticket_immediately_using_the_same_protocol
    attendance = begin_menu
    mirror('incoming', '2')
    mirror('outgoing', "Podemos ajudar em algo mais?\n1 - Voltar às dúvidas de Maringá\n2 - Falar com um atendente\n" \
                       "3 - Encerrar atendimento\nDigite 0 ou voltar para retornar ao menu anterior.")
    mirror('incoming', '3')
    mirror('outgoing', 'Suporte SIVISA+ agradece o seu contato e qualquer dúvida é só mandar um oi 😁.')
    demand = inactivity_demands.sole
    assert_equal 'faq', demand.source_context['ura_disposition']
    assert_confirmed_delivery(attendance, demand)
    assert_equal 'ura_faq_resolved', demand.reload.completion_cause
  end

  def test_human_takeover_even_if_returned_to_pending_cancels_the_wait
    attendance = begin_menu
    @conversation.update!(status: :open, assignee_id: @user.id)
    @conversation.update!(status: :pending, assignee_id: nil)
    travel 11.minutes do
      JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id)
      assert_equal 'cancelled', attendance.reload.resolution.dig('ura_wait', 'state')
      assert_empty inactivity_demands
    end
  end

  def test_existing_attendance_and_other_contacts_are_not_armed
    scope = ENV.fetch('BRANEF_URA_INACTIVITY_TEST_SCOPE')
    other = Contact.create!(account: @account, name: 'Outro contato de teste')
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, @test_config.id, other.id].join('/')
    mirror('incoming', 'Entrada anterior ao piloto')
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = scope
    mirror('outgoing', MENU)
    assert_nil @conversation.branef_attendances.open.sole.resolution['ura_wait']
  end

  def test_unrecognized_prompt_does_not_schedule_a_deadline
    mirror('incoming', 'Entrada sintética')
    mirror('outgoing', 'Outra pergunta')
    assert_nil @conversation.branef_attendances.open.sole.resolution.dig('ura_wait', 'deadline')
  end

  def inactivity_demands
    JrcServiceDesk::IntakeDemand.where(conversation: @conversation).where("source_context->>'ura_inactivity' = 'true'")
  end

  def deadline_jobs(attendance)
    ActiveJob::Base.queue_adapter.enqueued_jobs.select do |item|
      item[:job].name == 'JrcServiceDesk::UraMenuDeadlineJob' && item[:args] == [attendance.id]
    end
  end

  def scheduled_deadline(attendance)
    job = deadline_jobs(attendance).first
    assert job, 'the authenticated menu mirror must schedule its attendance deadline'
    wait = attendance.resolution.fetch('ura_wait')
    deadline = Time.iso8601(wait.fetch('deadline'))
    assert_in_delta deadline.to_f, job.fetch(:at), 0.001
    assert_in_delta 600, deadline - @conversation.messages.find(wait.fetch('menu_id')).created_at, 2
    deadline
  end

  def assert_confirmed_delivery(attendance, demand)
    repeat_delivery(demand)
    assert_equal 'confirmed', demand.reload.state
    assert_equal demand.remote_id, attendance.reload.remote_id
    assert_includes @remote.rows.fetch("Ticket/#{demand.remote_id}").fetch('name'), attendance.protocol
    assert_resolved_without_handoff
    assert_single_post('Ticket')
    assert_single_post('ITILSolution')
  end

  def configuration_without_category
    route = @test_config.mappings.deep_dup
    route.fetch('ura_inactivity_test').delete('category_id')
    @test_config.dup.tap { |config| config.update!(revision: 4, mappings: route) }
  end

  def assert_waiting_for_category(attendance)
    assert_equal 'category_pending', attendance.reload.resolution.dig('ura_wait', 'state')
    assert @conversation.reload.pending?
    assert_empty inactivity_demands
    assert_empty @remote.writes
  end

  def select_config(config)
    ENV['BRANEF_URA_INACTIVITY_TEST_SCOPE'] = [@account.id, @inbox.id, config.id, @conversation.contact_id].join('/')
  end
end
