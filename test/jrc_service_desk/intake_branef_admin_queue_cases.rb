# frozen_string_literal: true

module IntakeBranefAdminQueueCases
  def test_admin_queue_routes_only_the_three_selected_profiles
    with_admin_queues do |allowed|
      cases = [%w[sisvisa bahia], %w[sivisa_plus alagoinhas], %w[sivisa_plus itabuna], %w[sivisa_plus maringa]]
      cases.each_with_index do |(system, location), index|
        restart_attendance(@conversation.branef_attendances.open.sole) unless index.zero?
        handoff = transfer(admin_input(system, location))
        assert_equal (allowed[index] || @team).id, @conversation.reload.team_id
        assert_equal handoff.id, @apply.call(@conversation.display_id, @effect).id
      end
      assert_empty @remote.writes
    end
  end

  def test_admin_queue_ignores_stale_configuration_and_an_unstaffed_team
    with_admin_queues do |allowed|
      input = admin_input('sisvisa', 'bahia')
      transfer(input, revision: @config.revision - 1)
      assert_equal @team.id, @conversation.reload.team_id
      restart_attendance(@conversation.branef_attendances.open.sole)
      allowed.first.team_members.destroy_all
      transfer(input)
      assert_equal @team.id, @conversation.reload.team_id
    end
  end

  def test_admin_queue_keeps_regulado_in_support_and_masks_the_document_in_the_private_note
    with_admin_queues do
      document = "1#{'0' * 8}19"
      transfer(@input.merge('identifier' => document, 'email' => 'client@example.org'))
      assert_equal @team.id, @conversation.reload.team_id
      note = @conversation.messages.where(private: true).order(:id).last
      assert_includes note.content, 'Dados da coleta'
      assert_includes note.content, 'CPF •••• 0019'
      assert_equal false, note.content.include?(document)
      assert_equal false, note.content.include?('{"')
      assert note.additional_attributes['jrc_intake_handoff']
    end
  end

  private

  def admin_input(system, location)
    @input.merge('system' => system, 'location' => location, 'profile' => 'agente_da_visa', 'reason' => '', 'subject' => '')
  end

  def with_admin_queues
    old = ENV.fetch('BRANEF_JRC_SUPPORT_TEAM_IDS', nil)
    publish_profile_matrix
    @inbox.inbox_members.find_or_create_by!(user: @user)
    teams = ['Admin SISVISA', 'Admin Alagoinhas', 'Admin Itabuna', 'Admin Maringá'].map do |name|
      team = @account.teams.create!(name: name, allow_auto_assign: true)
      team.team_members.create!(user: @user)
      team
    end
    ENV['BRANEF_JRC_SUPPORT_TEAM_IDS'] = [@team.id, *teams.map(&:id)].join(',')
    yield teams.first(3)
  ensure
    ENV['BRANEF_JRC_SUPPORT_TEAM_IDS'] = old
  end
end
