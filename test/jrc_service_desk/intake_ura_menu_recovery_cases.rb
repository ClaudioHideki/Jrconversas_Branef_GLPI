# frozen_string_literal: true

require_relative 'intake_ura_menu_recovery_fixture'
require_relative 'intake_ura_menu_checksum_recovery_cases'
require_relative 'intake_ura_status_readback_cases'
require_relative 'intake_ura_written_recovery_cases'

module IntakeUraMenuRecoveryCases
  include IntakeUraMenuRecoveryFixture
  include IntakeUraMenuChecksumRecoveryCases
  include IntakeUraStatusReadbackCases
  include IntakeUraWrittenRecoveryCases

  def test_reviewed_nico_entry_recovers_the_original_episode_without_another_message_or_ticket
    attendance, menu = legacy_nico_entry
    message_ids = public_service_message_ids
    travel 11.minutes do
      2.times { recover_menu(attendance, menu) }
      assert_reviewed_menu_armed(attendance, menu, message_ids)
      2.times { JrcServiceDesk::UraMenuDeadlineJob.perform_now(attendance.id) }
      demand = inactivity_demands.sole
      assert_confirmed_delivery(attendance, demand)
      assert_recovered_bot_ticket(attendance, demand)
      assert_recovery_replayed(attendance, menu, demand, message_ids)
    end
  end

  def test_menu_recovery_requires_the_reviewed_protocol_and_control_revision
    attendance, menu = legacy_nico_entry
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu, protocol: 'JRC-invalid') }
      assert_raises(ArgumentError) { recover_menu(attendance, menu, control_revision: @conversation.reload.jrc_effect_control_revision + 1) }
      assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_cannot_override_human_takeover_even_when_returned_to_pending
    attendance, menu = legacy_nico_entry
    @conversation.update!(status: :open, assignee: @user)
    @conversation.update!(status: :pending, assignee: nil)
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_rejects_a_customer_reply_or_an_unconfirmed_menu
    attendance, menu = legacy_nico_entry
    travel 11.minutes do
      menu.update!(status: :sent)
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      menu.update!(status: :delivered)
      mirror('incoming', '1')
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_never_advances_a_menu_that_has_not_waited_ten_minutes
    attendance, menu = legacy_nico_entry
    assert_raises(ArgumentError) { recover_menu(attendance, menu) }
    assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
    assert_empty inactivity_demands
  end

  def test_menu_recovery_revalidates_the_original_service_credential
    attendance, menu = legacy_nico_entry
    @access_token.update!(token: SecureRandom.hex(24))
    travel 11.minutes do
      assert_raises(Pundit::NotAuthorizedError) { recover_menu(attendance, menu) }
      assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
      assert_empty inactivity_demands
    end
  end
end
