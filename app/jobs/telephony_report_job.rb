class TelephonyReportJob < ApplicationJob
  queue_as :low

  def perform(id, action = 'generate')
    claimed = false
    report = TelephonyReport.find_by(id: id)
    return unless report
    return report.destroy! if action == 'expire' && report.expires_at <= Time.current

    report.with_lock do
      return unless report.state == 'queued'

      report.update!(state: 'running')
      claimed = true
    end
    integration = report.account.telephony_integration
    unless report.account_user.reload.administrator? && report.account_user.custom_role_id.nil?
      raise Hodupbx::CallHistoryService::Error.new('Acesso revogado', code: :forbidden)
    end
    raise Hodupbx::CallHistoryService::Error.new('Configuração alterada', code: :configuration_changed) unless report.accessible?(integration)
    rows = []
    coverage = []
    selection = report.selection
    integration.report_extensions.select { |entry| selection.fetch('extensions').include?(entry['extension']) }.each do |entry|
      raise Hodupbx::CallHistoryService::Error.new('Configuração alterada', code: :configuration_changed) unless report.accessible?(integration.reload)
      unless report.account_user.reload.administrator? && report.account_user.custom_role_id.nil?
        raise Hodupbx::CallHistoryService::Error.new('Acesso revogado', code: :forbidden)
      end

      begin
        result = Hodupbx::CallHistoryService.new(integration: integration, extension: entry.fetch('extension'), purpose: :report,
                                                start_date: Date.iso8601(selection.fetch('start_date')),
                                                end_date: Date.iso8601(selection.fetch('end_date'))).call
        range = Date.iso8601(selection.fetch('start_date'))..Date.iso8601(selection.fetch('end_date'))
        if result[:calls].any? { |row| row['started_at'] && !range.cover?(Date.iso8601(row['started_at'][0, 10])) }
          raise Hodupbx::CallHistoryService::Error.new('Período incompatível na origem', code: :invalid_response)
        end
        rows.concat(result[:calls].map { |row| row.merge('name' => entry['name'], 'department' => entry['department']) })
        coverage << entry.slice('extension', 'name', 'department').merge('state' => 'complete', 'count' => result[:count])
      rescue Hodupbx::CallHistoryService::Error => e
        coverage << entry.slice('extension', 'name', 'department').merge('state' => 'failed', 'error' => e.code.to_s)
      end
      raise Hodupbx::CallHistoryService::Error.new('Consulta excede o limite', code: :report_too_large) if rows.to_json.bytesize > 20.megabytes

      report.update!(result: { 'coverage' => coverage })
    end
    failed = coverage.count { |entry| entry['state'] == 'failed' }
    report.update!(state: failed == coverage.size ? 'failed' : (failed.positive? ? 'partial' : 'complete'),
                   result: { 'rows' => rows, 'coverage' => coverage, 'fetched_at' => Time.current.iso8601,
                             'timezone' => integration.cdr_timezone, 'unique_calls' => nil,
                             'provider_pagination' => 'not_documented' })
  rescue StandardError => e
    # Never persist raw exception messages, response bodies or credentials.
    code = e.is_a?(Hodupbx::CallHistoryService::Error) ? e.code.to_s : 'internal_error'
    report&.update!(state: 'failed', error_code: code, result: {})
  ensure
    self.class.set(wait_until: report.expires_at).perform_later(report.id, 'expire') if claimed && report.expires_at > Time.current
  end
end
