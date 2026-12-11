# frozen_string_literal: true

module IntakeUraMenuChecksumRecoveryCases
  def test_menu_recovery_requires_explicit_review_of_a_stale_configured_checksum
    attendance, menu = legacy_nico_entry
    previous = stale_menu_checksum(attendance)
    message_ids = public_service_message_ids
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu) }
      recover_menu(attendance, menu, previous_menu_sha256: previous)
      assert_reviewed_menu_armed(attendance, menu, message_ids)
      wait = attendance.reload.resolution.fetch('ura_wait')
      assert_equal ENV.fetch('BRANEF_URA_MENU_SHA256'), wait.fetch('menu_sha256')
      assert_equal previous, wait.fetch('reviewed_menu').fetch('previous_menu_sha256')
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_cannot_use_an_unreviewed_previous_checksum
    attendance, menu = legacy_nico_entry
    stale_menu_checksum(attendance)
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu, previous_menu_sha256: Digest::SHA256.hexdigest('another synthetic menu')) }
      assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
      assert_empty inactivity_demands
    end
  end

  def test_menu_recovery_still_requires_the_current_exact_menu_after_checksum_review
    attendance, menu = legacy_nico_entry
    previous = stale_menu_checksum(attendance)
    menu.update!(content: 'Changed synthetic menu')
    travel 11.minutes do
      assert_raises(ArgumentError) { recover_menu(attendance, menu, previous_menu_sha256: previous) }
      assert_nil attendance.reload.resolution.dig('ura_wait', 'deadline')
      assert_empty inactivity_demands
    end
  end

  def stale_menu_checksum(attendance)
    previous = Digest::SHA256.hexdigest('previous synthetic menu configuration')
    resolution = attendance.resolution.deep_dup
    resolution.fetch('ura_wait')['menu_sha256'] = previous
    attendance.update!(resolution: resolution)
    previous
  end
end
