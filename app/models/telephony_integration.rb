# == Schema Information
#
# Table name: telephony_integrations
#
#  id                  :bigint           not null, primary key
#  cdr_api_version     :string           default("v1.4"), not null
#  cdr_base_url        :string           default("https://portal-cloud.jrcpabx.com.br"), not null
#  cdr_token           :text
#  default_period_days :integer          default(7), not null
#  history_enabled     :boolean          default(FALSE), not null
#  provider            :string           default("hodupbx"), not null
#  tenant_type         :string           default("TENANT"), not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  account_id          :bigint           not null
#
# Indexes
#
#  index_telephony_integrations_on_account_id  (account_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id)
#
require 'csv'

class TelephonyIntegration < ApplicationRecord
  PROVIDERS = %w[hodupbx].freeze
  PERIODS = [1, 7, 30].freeze

  belongs_to :account

  encrypts :cdr_token
  encrypts :pabx_username, :pabx_password

  validate :valid_pabx_settings

  validates :account_id, uniqueness: true
  validates :provider, inclusion: { in: PROVIDERS }
  validates :cdr_base_url, :cdr_api_version, :tenant_type, presence: true
  validates :cdr_api_version, format: { with: /\Av\d+(?:\.\d+)*\z/ }
  validates :tenant_type, format: { with: /\A[A-Z_]+\z/ }
  validates :default_period_days, inclusion: { in: PERIODS }
  validates :cdr_token, presence: true, if: :history_enabled?
  validates :cdr_token, presence: true, if: :reports_enabled?
  validates :cdr_date_format, inclusion: { in: %w[dmy iso] }
  validates :cdr_timezone, inclusion: { in: ActiveSupport::TimeZone.all.map(&:name) + ActiveSupport::TimeZone::MAPPING.values }
  validate :valid_report_extensions
  validate :secure_cdr_base_url

  def reports_fingerprint
    extensions = report_extensions.sort_by { |row| row.fetch('extension') }.map { |row| row.sort.to_h }
    Digest::SHA256.hexdigest([account_id, cdr_base_url, cdr_api_version, tenant_type, cdr_date_format,
                             cdr_timezone, extensions, cdr_token, reports_enabled].to_json)
  end

  def configured?
    history_enabled? && cdr_token.present? && cdr_base_url.present? && cdr_api_version.present?
  end

  def reports_configured?
    reports_enabled? && cdr_token.present? && report_extensions.any?
  end

  private

  def valid_report_extensions
    rows = report_extensions
    valid = rows.is_a?(Array) && rows.size <= 100 && rows.all? do |row|
      row.is_a?(Hash) && (row.keys - %w[extension name department user_id]).empty? &&
        /\A[0-9]{1,20}\z/.match?(row['extension'].to_s) && row['name'].is_a?(String) && row['name'].length.between?(1, 120) &&
        (row['department'].nil? || (row['department'].is_a?(String) && row['department'].length <= 120)) &&
        (row['user_id'].blank? || (/\A\d+\z/.match?(row['user_id'].to_s) && account&.users&.exists?(id: row['user_id'])))
    end
    valid &&= rows.map { |row| row['extension'] }.uniq.size == rows.size
    valid &&= !reports_enabled? || rows.any?
    errors.add(:report_extensions, 'invalid') unless valid
  end

  def valid_pabx_settings
    Pabx::Settings.new(self).validate! if pabx_settings.present?
  rescue Pabx::Error => e
    errors.add(:pabx_settings, e.code)
  end

  def secure_cdr_base_url
    uri = URI.parse(cdr_base_url.to_s)
    return if uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.blank? &&
              uri.query.nil? && uri.fragment.nil? && ['', '/'].include?(uri.path) && uri.port == 443

    errors.add(:cdr_base_url, 'deve ser uma URL HTTPS válida')
  rescue URI::InvalidURIError
    errors.add(:cdr_base_url, 'deve ser uma URL HTTPS válida')
  end
end
