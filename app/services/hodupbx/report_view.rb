class Hodupbx::ReportView
  attr_reader :rows, :summary, :coverage

  def initialize(report, filters = {})
    @rows = report.result.fetch('rows', [])
    extensions = Array(filters['extensions']).map(&:to_s)
    @rows = @rows.select { |row| extensions.include?(row['extension']) } if extensions.any?
    %w[direction status hangup_reason department].each do |key|
      @rows = @rows.select { |row| row[key] == filters[key] } if filters[key].present?
    end
    query = filters['search'].to_s[0, 160].downcase
    if query.present?
      @rows = @rows.select { |row| %w[name extension caller caller_name callee callee_name].any? { |key| row[key].to_s.downcase.include?(query) } }
    end
    field = { 'oldest' => 'started_at', 'duration' => 'total_duration_seconds', 'name' => 'name', 'extension' => 'extension' }
            .fetch(filters['order'], 'started_at')
    @rows = @rows.sort_by { |row| [row[field] || (field == 'total_duration_seconds' ? -1 : ''), row['id'].to_s] }
    @rows.reverse! unless %w[oldest name extension].include?(filters['order'])
    @summary = Hodupbx::ReportMetrics.new(@rows).call
    @coverage = report.result.fetch('coverage', [])
    @coverage = @coverage.select { |entry| extensions.include?(entry['extension']) } if extensions.any?
  end
end
