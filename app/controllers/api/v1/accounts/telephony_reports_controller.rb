class Api::V1::Accounts::TelephonyReportsController < Api::V1::Accounts::BaseController
  before_action :authorize_reports!
  before_action :private_response

  def configuration
    render json: { enabled: true, extensions: integration.report_extensions.map { |row| row.slice('extension', 'name', 'department') },
                   timezone: integration.cdr_timezone, today: Time.find_zone!(integration.cdr_timezone).today.iso8601,
                   default_period_days: integration.default_period_days, max_period_days: 31 }
  end

  def create
    selection = requested_selection
    report = nil
    created = false
    integration.with_lock do
      TelephonyReport.where(account: Current.account, state: %w[queued running]).where.not(fingerprint: integration.reports_fingerprint)
                     .update_all(state: 'expired', result: {}, updated_at: Time.current)
      active = TelephonyReport.where(account: Current.account, state: %w[queued running]).where('expires_at > ?', Time.current).first
      if active
        return render json: { error: 'query_in_progress', id: active.id }, status: :conflict if active.selection != selection

        report = active
      else
        report = TelephonyReport.create!(account: Current.account, account_user: Current.account_user,
                                         selection: selection, fingerprint: integration.reports_fingerprint, expires_at: 24.hours.from_now)
        created = true
      end
    end
    if created
      TelephonyReportJob.set(wait_until: report.expires_at).perform_later(report.id, 'expire')
      TelephonyReportJob.perform_later(report.id)
    end
    render json: { id: report.id, state: report.state }, status: :accepted
  rescue ArgumentError, TypeError, KeyError, ActionController::ParameterMissing
    render json: { error: 'invalid_selection' }, status: :unprocessable_entity
  rescue ActiveJob::EnqueueError
    report&.destroy!
    render json: { error: 'job_unavailable' }, status: :service_unavailable
  end

  def show
    report = find_report
    view = Hodupbx::ReportView.new(report, report_filters)
    page = params.fetch(:page, 1).to_i.clamp(1, 1_000_000)
    per_page = params.fetch(:per_page, 25).to_i.clamp(1, 100)
    render json: { id: report.id, state: report.state, error: report.error_code, selection: report.selection,
                   fetched_at: report.result['fetched_at'], timezone: report.result['timezone'], coverage: view.coverage,
                   summary: view.summary, count: view.rows.size, page: page, per_page: per_page,
                   calls: view.rows.slice((page - 1) * per_page, per_page) || [] }
  end

  def export
    report = find_report
    return render json: { error: 'report_not_ready' }, status: :conflict unless %w[complete partial].include?(report.state)

    view = Hodupbx::ReportView.new(report, report_filters)
    exporter = Hodupbx::ReportExport.new(report: report, view: view, account_name: Current.account.name)
    case params[:file_type]
    when 'csv'
      send_data exporter.csv, filename: 'telefonia.csv', type: 'text/csv; charset=utf-8'
    when 'xlsx'
      send_data exporter.xlsx, filename: 'telefonia.xlsx', type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
    when 'html'
      response.headers['Content-Security-Policy'] = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"
      send_data exporter.html, filename: 'telefonia.html', type: 'text/html; charset=utf-8'
    else
      head :unprocessable_entity
    end
  end

  private

  def integration
    @integration ||= Current.account.telephony_integration
  end

  def authorize_reports!
    member = Current.account_user
    head :forbidden unless member&.administrator? && member.custom_role_id.nil? && integration&.reports_enabled?
  end

  def private_response
    response.headers['Cache-Control'] = 'private, no-store'
    response.headers['X-Content-Type-Options'] = 'nosniff'
  end

  def find_report
    report = TelephonyReport.where(account: Current.account).find(params[:id])
    raise ActiveRecord::RecordNotFound unless report.accessible?(integration)

    if %w[queued running].include?(report.state) && report.updated_at < 40.minutes.ago
      report.update!(state: 'failed', error_code: 'query_expired', result: {})
    end
    report
  end

  def requested_selection
    from = Date.iso8601(params.require(:start_date))
    to = Date.iso8601(params.require(:end_date))
    raise ArgumentError if from > to || (to - from).to_i >= 31

    allowed = integration.report_extensions.map { |row| row.fetch('extension') }
    values = params[:extensions] || []
    raise ArgumentError unless values.is_a?(Array) && values.all? { |value| value.is_a?(String) }

    requested = values.uniq.sort
    requested = allowed.sort if requested.empty?
    raise ArgumentError if requested.empty? || requested.size > 100 || (requested - allowed).any?

    { 'start_date' => from.iso8601, 'end_date' => to.iso8601, 'extensions' => requested }
  end

  def report_filters
    params.permit(:direction, :status, :hangup_reason, :department, :search, :order, extensions: []).to_h
  end
end
