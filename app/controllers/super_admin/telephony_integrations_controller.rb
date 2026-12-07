require 'csv'

class SuperAdmin::TelephonyIntegrationsController < SuperAdmin::ApplicationController
  before_action :set_account

  def update
    integration = @account.telephony_integration || @account.build_telephony_integration
    attributes = integration_params.to_h
    if attributes.key?('report_extensions_csv')
      csv = attributes.delete('report_extensions_csv').to_s
      raise ArgumentError if csv.bytesize > 50_000

      attributes['report_extensions'] = CSV.parse(csv, headers: true).map do |row|
        { 'extension' => row['extension'].to_s.strip, 'name' => row['name'].to_s.strip,
          'department' => row['department'].to_s.strip, 'user_id' => row['user_id'].presence }
      end
    end
    attributes.delete('cdr_token') if attributes['cdr_token'].blank? && integration.persisted?
    integration.assign_attributes(attributes)
    integration.report_diagnostic = {} if integration.changed?
    integration.save!
    Rails.logger.info({ event: 'telephony_configuration_updated', account_id: @account.id,
                        actor_id: current_super_admin.id, fields: integration.saved_changes.keys }.to_json)

    redirect_to configuration_path, notice: I18n.t('super_admin.telephony_integrations.saved')
  rescue ActiveRecord::RecordInvalid => e
    redirect_to configuration_path, alert: e.record.errors.full_messages.to_sentence
  rescue CSV::MalformedCSVError, ArgumentError
    redirect_to configuration_path, alert: I18n.t('telephony_reports.invalid_extensions')
  end

  def test_connection
    integration = @account.telephony_integration
    extension = integration&.report_extensions&.find { |row| row['extension'] == params[:extension] }&.fetch('extension')
    extension ||= integration&.report_extensions&.first&.fetch('extension')
    extension ||= eligible_credentials.first&.history_extension
    return redirect_to(configuration_path, alert: I18n.t('super_admin.telephony_integrations.missing')) if integration&.cdr_token.blank?
    return redirect_to(configuration_path, alert: I18n.t('super_admin.telephony_integrations.no_extension')) unless extension

    result = connection_test_result(integration, extension)
    integration.update!(report_diagnostic: { 'state' => 'success', 'count' => result[:count], 'tested_at' => Time.current.iso8601,
                                           'extension' => extension, 'scope' => 'extension_query_only' })
    redirect_to configuration_path,
                notice: I18n.t('super_admin.telephony_integrations.test_success', count: result[:count])
  rescue Hodupbx::CallHistoryService::Error => e
    integration&.update!(report_diagnostic: { 'state' => 'failed', 'error' => e.code.to_s, 'tested_at' => Time.current.iso8601 })
    redirect_to configuration_path, alert: safe_error_message(e.code)
  end

  private

  def set_account
    @account = Account.find(params[:account_id])
  end

  def eligible_credentials
    @account.sip_credentials
            .where(enabled: true)
            .where.not(user_id: SuperAdmin.select(:id))
            .order(:user_id)
  end

  def integration_params
    params.require(:telephony_integration).permit(
      :provider, :history_enabled, :cdr_base_url, :cdr_api_version, :cdr_token, :tenant_type, :default_period_days,
      :reports_enabled, :cdr_date_format, :cdr_timezone, :report_extensions_csv
    )
  end

  def connection_test_result(integration, extension)
    test_integration = integration.dup
    test_integration.history_enabled = true
    Hodupbx::CallHistoryService.new(
      integration: test_integration,
      extension: extension,
      start_date: Time.find_zone!(integration.cdr_timezone).today,
      end_date: Time.find_zone!(integration.cdr_timezone).today
    ).call
  end

  def configuration_path
    super_admin_sip_credentials_path(account_id: @account.id)
  end

  def safe_error_message(code)
    return I18n.t('super_admin.telephony_integrations.invalid_credentials') if code == :invalid_credentials
    return I18n.t('super_admin.telephony_integrations.timeout') if code == :timeout
    return I18n.t('telephony_reports.invalid_date_format') if code == :invalid_date_format
    return I18n.t('telephony_reports.rate_limited') if code == :rate_limited

    I18n.t('super_admin.telephony_integrations.test_error')
  end
end
