# frozen_string_literal: true

require_relative 'intake_delivery_test_helper'
require_relative 'intake_branef_admin_queue_cases'

module BranefRouteFixtures
  BAHIA_SELECTION = {
    'system' => 'sisvisa', 'profile' => 'regulado', 'location' => 'bahia', 'reason' => 'question', 'subject' => 'acesso_e_cadastro'
  }.freeze
  PROFILE_LABELS = [
    %w[sisvisa agente_da_visa bahia admin-sisvisa #EB144C],
    %w[sivisa_plus agente_da_visa itabuna admin-sivisa-plus #FCB900],
    %w[sivisa_plus agente_da_visa alagoinhas admin-sivisa-plus #FCB900],
    %w[sivisa_plus agente_da_visa maringa admin-sivisa-plus #FCB900],
    %w[sivisa_plus regulado maringa regulado-maringa #FCB900],
    %w[sisvisa regulado bahia regulado-sisvisa #F78DA7],
    %w[sivisa_plus regulado itabuna regulado-sisvisa-plus-itabuna #FFFF00],
    %w[sivisa_plus regulado alagoinhas regulado-sivisa-plus-alagoinhas #FFF000],
    ['pgcp', nil, 'sesab', 'pgcp', '#0693E3']
  ].freeze

  def test_authenticated_menu_can_fill_a_partial_handoff_for_the_same_profile
    attendance = @conversation.branef_attendances.open.sole
    attendance.update!(resolution: { 'ura_wait' => { 'state' => 'cancelled', 'navigation' => BAHIA_SELECTION } })
    transfer(@input.merge('reason' => '', 'subject' => ''))
    assert_prefilled_category(preview)
    assert_empty @remote.writes
  end

  def test_bot_uses_only_an_unambiguous_route_for_the_current_inbox
    choice = JrcServiceDesk::Intake::UraSelection
    path = BAHIA_SELECTION
    expected = bahia_route.slice('entity_id', 'category_id')
    assert_equal expected, choice.bot_route(@conversation, path)
    assert_equal expected.slice('entity_id'), choice.bot_route(@conversation, path.except('subject'))
    assert_empty choice.bot_route(@conversation, path.merge('location' => 'maringa'))
    @config.update!(current: false)
    create_configuration(@config.catalogue, [bahia_route, bahia_route.merge('category_id' => 59)], 4)
    assert_equal expected.slice('entity_id'), choice.bot_route(@conversation, path)
  end

  private

  def configure_glpi_source
    @remote.rows['ITILCategory/58'] = @remote.rows.fetch('ITILCategory/10').merge('id' => 58)
    @remote.rows['RequestType/8'] = { 'id' => 8, 'name' => 'WhatsApp' }
    @remote.rows.fetch('SLA/30').merge!('number_time' => 24, 'definition_time' => 'hour')
  end

  def bahia_catalogue
    catalogue = @catalogue.deep_dup
    system = catalogue.fetch('systems').first
    system['code'] = 'sisvisa'
    system.fetch('locations') << { 'code' => 'bahia', 'label' => 'Bahia' }
    system.fetch('profiles').first['code'] = 'regulado'
    system.fetch('reasons').first.fetch('subjects').first.merge!('code' => 'acesso_e_cadastro', 'label' => 'Acesso e Cadastro')
    catalogue
  end

  def bahia_route
    @delivery_configuration.mappings.fetch('routes').first.merge(
      BAHIA_SELECTION,
      'category_id' => 58, 'requester_policy' => 'email_or_anonymous',
      'requester_approved' => true, 'creation_attributes' => true, 'request_type_id' => 8
    )
  end

  def create_configuration(catalogue, routes, revision)
    JrcServiceDesk::IntakeConfiguration.create!(
      account: @account, inbox: @inbox, created_by_account_user: @member, revision: revision, current: true,
      enabled: true, remote_writes_enabled: true, mode: 'on_handoff', catalogue: catalogue, mappings: { 'routes' => routes }
    )
  end

  def publish_profile_matrix
    @config.update!(current: false)
    catalogue = @config.catalogue.deep_dup
    example = catalogue.fetch('systems').first
    catalogue['systems'] = PROFILE_LABELS.group_by(&:first).map { |system, rows| profile_system(example, system, rows) }
    routes = PROFILE_LABELS.map do |system, profile, location, *|
      @config.mappings.fetch('routes').first.merge('system' => system, 'profile' => profile, 'location' => location)
    end
    @config = create_configuration(catalogue, routes, 4)
  end

  def profile_system(example, system, rows)
    profiles = rows.filter_map { |row| row[1] }.uniq
    locations = rows.pluck(2).uniq
    example.merge(
      'code' => system, 'profiles' => named_codes(profiles), 'locations' => named_codes(locations), 'reasons' => [example.fetch('reasons').first]
    )
  end

  def named_codes(codes) = codes.map { |code| { 'code' => code, 'label' => code } }
end

class BranefRouteHandoffIntegrationTest < IntakeDeliveryTest
  include BranefRouteFixtures
  include IntakeBranefAdminQueueCases

  def setup
    super
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = @account.id.to_s
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = @inbox.id.to_s
    @configuration.update!(current: false)
    configure_glpi_source
    @config = create_configuration(bahia_catalogue, [bahia_route], 3)
    @input = BAHIA_SELECTION.merge('identifier' => '', 'email' => '', 'description' => '')
    @conversation.messages.create!(account: @account, inbox: @inbox, sender: @conversation.contact, message_type: :incoming, content: 'Olá')
    @team = Team.create!(account: @account, name: 'N1 sintético', allow_auto_assign: false)
    @label = @account.labels.create!(title: 'regulado-sisvisa', color: '#F78DA7', description: 'Regulado SISVISA')
    @conversation.update!(label_list: ['anterior'])
  end

  def teardown
    ENV.delete('BRANEF_GLPI_RESOLUTION_ACCOUNT_ID')
    ENV.delete('BRANEF_GLPI_RESOLUTION_INBOX_IDS')
    super
  end

  def transfer(input = @input, revision: @config.revision)
    args = { 'command' => 'service_desk_handoff', 'phase' => 'handoff', 'configuration_id' => @config.id, 'configuration_revision' => revision,
             'episode_key' => SecureRandom.uuid, 'target' => { 'team_id' => @team.id, 'agent_id' => nil }, 'input' => input }
    @effect = { 'organization_id' => @organization, 'integration_id' => @integration,
                'operation_id' => SecureRandom.uuid, 'dispatch_proof' => SecureRandom.uuid, 'inbox_id' => @inbox.id.to_s,
                'remote_contact_id' => @conversation.contact_id.to_s,
                'expected_control_revision' => @conversation.reload.jrc_effect_control_revision.to_s,
                'operation' => 'domain', 'value_json' => JSON.generate(args) }
    @apply = JrcFlowEffects::Apply.new(account: @account, user: @user, access_token: @access_token)
    @apply.call(@conversation.display_id, @effect)
  end

  def preview = JrcServiceDesk::BranefResolution::Request.new(@conversation.reload, @member).preview

  def test_triage_passes_only_valid_email_to_the_current_attendance
    input = %w[system location reason subject identifier description].index_with { '' }
    transfer(input.merge('email' => 'triage@example.org'))
    assert_equal 'triage@example.org', preview.fetch(:requester_email)
    assert_nil preview[:route_index]
    assert_equal ['anterior'], @conversation.reload.label_list
    assert_empty @remote.writes
  end

  def test_document_without_email_is_masked_and_does_not_inherit_contact_email
    @conversation.contact.update!(email: 'previous@example.org')
    document = "1#{'0' * 8}19"
    transfer(@input.merge('identifier' => document))
    assert_equal 'CPF •••• 0019', preview.fetch(:requester_document)
    assert_nil preview.fetch(:requester_email)
    assert preview.fetch(:routes).first.fetch(:email_optional)
    assert_empty @remote.writes
  end

  def test_invalid_document_and_email_do_not_block_triage_or_create_requester
    input = %w[system location reason subject description].index_with { '' }
    transfer(input.merge('identifier' => '0' * 11, 'email' => 'pular'))
    assert_nil preview.fetch(:requester_document)
    assert_nil preview.fetch(:requester_email)
    assert_equal @team.id, @conversation.reload.team_id
    assert_empty @remote.writes
  end

  def test_external_team_is_redirected_to_local_support_without_a_ticket
    support = Team.create!(account: @account, name: 'Synthetic support', allow_auto_assign: true)
    ENV['BRANEF_JRC_SUPPORT_TEAM_IDS'] = support.id.to_s
    transfer
    assert_equal support.id, @conversation.reload.team_id
    assert_equal false, @conversation.update(team: @team)
    @conversation.reload
    assert_nil @conversation.assignee_id
    assert_empty @remote.writes
  ensure
    ENV.delete('BRANEF_JRC_SUPPORT_TEAM_IDS')
  end

  def test_structured_handoff_prefills_category_without_queuing_a_ticket_and_preserves_other_labels
    demands = JrcServiceDesk::IntakeDemand.where(account: @account, conversation: @conversation)
    initial = demands.count
    receipt = transfer
    assert_equal receipt.id, @apply.call(@conversation.display_id, @effect).id
    assert_equal initial, demands.count
    assert_equal @team.id, @conversation.reload.team_id
    assert_equal %w[anterior regulado-sisvisa], @conversation.label_list.sort
    draft = preview
    assert_prefilled_category(draft)
    assert_empty @remote.writes
    result = close_with_edited_subject(draft)
    assert_confirmed_ticket(result)
  end

  def test_only_a_profile_applies_its_label_and_offers_manual_category
    transfer(@input.merge('reason' => '', 'subject' => ''))
    assert_includes @conversation.reload.label_list, @label.title
    assert_nil preview[:route_index]
    assert_nil preview[:subject]
  end

  def test_stale_configuration_does_not_label_or_recommend
    transfer(revision: @config.revision - 1)
    assert_equal ['anterior'], @conversation.reload.label_list
    assert_nil preview[:route_index]
  end

  def test_new_attendance_has_no_previous_route_or_subject_even_with_the_same_contact
    transfer
    @conversation.branef_attendances.open.first.update!(closed_at: Time.current, state: 'confirmed')
    @conversation.messages.create!(account: @account, inbox: @inbox, sender: @conversation.contact, message_type: :incoming,
                                   content: 'Acesso e Cadastro')
    assert_nil preview[:route_index]
    assert_nil preview[:subject]
  end

  def test_unselected_inbox_preserves_assignment_and_existing_labels
    ENV.delete('BRANEF_GLPI_RESOLUTION_INBOX_IDS')
    transfer
    assert_equal ['anterior'], @conversation.reload.label_list
    assert_equal @team.id, @conversation.team_id
  end

  def test_wrong_label_color_preserves_the_existing_definition_and_handoff
    @label.update!(color: '#111111')
    transfer
    assert_equal ['anterior'], @conversation.reload.label_list
    assert_equal @team.id, @conversation.team_id
    assert_equal 0, preview.fetch(:route_index)
  end

  def test_duplicate_routes_require_a_manual_choice
    @config.update!(current: false)
    route = @config.mappings.fetch('routes').first
    @config = create_configuration(@config.catalogue, [route, route.merge('category_id' => 59)], 4)
    transfer
    assert_nil preview[:route_index]
    assert_equal [0, 1], preview[:routes].pluck(:index)
  end

  def test_new_protocol_preserves_manual_labels_and_replaces_previous_automatic_label
    publish_profile_matrix
    @account.labels.create!(title: 'pgcp', color: '#0693E3')
    transfer
    first = @conversation.reload.branef_attendances.open.sole
    assert_includes @conversation.label_list, 'regulado-sisvisa'
    restart_attendance(first)
    assert_operator first.protocol, :!=, @conversation.branef_attendances.open.sole.protocol
    transfer(@input.merge('system' => 'pgcp', 'profile' => nil, 'location' => 'sesab', 'reason' => '', 'subject' => '').compact)
    assert_equal %w[anterior pgcp], @conversation.reload.label_list.sort
  end

  def test_each_approved_profile_adds_its_own_native_label
    publish_profile_matrix
    expected = ['anterior']
    PROFILE_LABELS.each do |system, profile, location, title, color|
      @account.labels.find_or_create_by!(title: title, color: color)
      @conversation.update!(status: :pending, team_id: nil)
      transfer(@input.merge('system' => system, 'profile' => profile, 'location' => location, 'reason' => '', 'subject' => '').compact)
      expected |= [title]
      assert_equal expected.sort, @conversation.reload.label_list.sort
    end
  end

  private

  def restart_attendance(first)
    first.update!(state: 'closed', closed_at: Time.current)
    @conversation.update!(status: :pending, team_id: nil)
    @conversation.messages.create!(account: @account, inbox: @inbox, sender: @conversation.contact, message_type: :incoming, content: 'New cycle')
    @conversation.reload.update!(status: :pending)
  end

  def assert_prefilled_category(draft)
    assert_equal 0, draft.fetch(:route_index)
    assert_equal 'Acesso e Cadastro', draft.fetch(:subject)
    assert_equal 58, @config.mappings['routes'][draft[:route_index]]['category_id']
  end

  def close_with_edited_subject(draft)
    request = JrcServiceDesk::BranefResolution::Request.new(@conversation, @member)
    result = request.close(configuration_id: @config.id, route_index: draft[:route_index], subject: 'Assunto editado')
    assert_equal 'Assunto editado', result.resolution['subject']
    JrcServiceDesk::Glpi::Client.stub(:new, @remote) do
      2.times { JrcServiceDesk::BranefResolutionJob.perform_now(result.id) }
    end
    result
  end

  def assert_confirmed_ticket(result)
    assert_equal 'confirmed', result.reload.state, result.error_code
    ticket = @remote.rows.fetch("Ticket/#{result.remote_id}")
    assert_equal 58, ticket['itilcategories_id']
    assert_equal 3, ticket['status']
    assert_equal "[#{result.protocol}] Assunto editado", ticket['name']
    assert_equal(1, @remote.writes.count { |verb, type, *| verb == :post && type == 'Ticket' })
  end
end
