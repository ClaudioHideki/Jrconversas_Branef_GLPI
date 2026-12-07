module Hodupbx
  class ReportMetrics
    def initialize(rows)
      @rows = rows
    end

    def call
      summary(@rows).merge(
        'unique_calls' => nil,
        'directions' => counts('direction'), 'statuses' => counts('status'),
        'reasons' => counts('hangup_reason'), 'hangup_by' => counts('hangup_by'),
        'by_extension' => groups('extension'), 'by_day' => timeline(0, 10), 'by_hour' => timeline(11, 2)
      )
    end

    private

    def summary(rows)
      answered = rows.select { |row| row['status'] == 'answered' }
      inbound = rows.select { |row| row['direction'] == 'inbound' }
      talk = answered.filter_map { |row| row['talk_duration_seconds'] }
      durations = rows.filter_map { |row| row['total_duration_seconds'] }
      delays = answered.filter_map { |row| row['answer_delay_seconds'] }
      { 'total' => rows.size, 'answered' => answered.size,
        'unanswered' => rows.count { |row| row['status'] == 'unanswered' },
        'inbound' => inbound.size, 'outbound' => rows.count { |row| row['direction'] == 'outbound' },
        'local' => rows.count { |row| row['direction'] == 'local' },
        'number_failures' => rows.count { |row| row['hangup_reason'] == 'UNALLOCATED_NUMBER' },
        'answer_rate' => rate(answered.size, rows.size),
        'inbound_answer_rate' => rate(inbound.count { |row| row['status'] == 'answered' }, inbound.size),
        'talk_seconds' => talk.sum, 'talk_count' => talk.size,
        'duration_seconds' => durations.sum, 'duration_count' => durations.size,
        'tma_seconds' => average(talk), 'tma_count' => talk.size,
        'average_duration_seconds' => average(durations),
        'average_answer_delay_seconds' => average(delays), 'answer_delay_count' => delays.size }
    end

    def rate(numerator, denominator)
      (100.0 * numerator / denominator).round(2) if denominator.positive?
    end

    def average(values)
      (values.sum.to_f / values.size).round(2) unless values.empty?
    end

    def counts(field)
      @rows.group_by { |row| row[field] || 'unknown' }.transform_values(&:size)
    end

    def groups(field)
      @rows.group_by { |row| row[field] }.transform_values { |rows| summary(rows) }
    end

    def timeline(start, length)
      @rows.select { |row| row['started_at'] }.group_by { |row| row['started_at'][start, length] }
           .sort.to_h.transform_values { |rows| summary(rows) }
    end
  end
end
