class TelephonyReport < ApplicationRecord
  belongs_to :account
  belongs_to :account_user
  validates :state, inclusion: { in: %w[queued running complete partial failed expired] }
  validates :fingerprint, :expires_at, presence: true

  def accessible?(integration)
    integration&.reports_enabled? && expires_at > Time.current && fingerprint == integration.reports_fingerprint
  end
end
