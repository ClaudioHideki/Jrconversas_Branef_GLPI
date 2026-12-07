require 'date'
require 'time'

module Hodupbx
  # A report deliberately excludes recording URLs and arbitrary provider fields.
  class ReportNormalizer
    DIRECTIONS = { 'INBOUND' => 'inbound', 'OUTBOUND' => 'outbound', 'LOCAL' => 'local' }.freeze
    STATUSES = { 'answered' => 'answered', 'unanswered' => 'unanswered', 'busy' => 'busy',
                 'cancelled' => 'cancelled', 'canceled' => 'cancelled', 'failed' => 'failed' }.freeze
    TEXT_FIELDS = %w[callid unique_token caller caller_name callee callee_name forward forward_name did hangup_by hangup_reason].freeze

    def initialize(zone:)
      @zone = zone
    end

    def call(record, extension)
      row = TEXT_FIELDS.to_h { |key| [key, text(record[key])] }
      row['id'] = row.delete('callid')
      row['unique_id'] = row.delete('unique_token')
      row['extension'] = extension
      row['direction_original'] = text(record['call_direction'])
      row['direction'] = DIRECTIONS.fetch(record['call_direction'].to_s.upcase, 'unknown')
      row['status_original'] = text(record['call_status'])
      row['status'] = STATUSES.fetch(record['call_status'].to_s.downcase, 'unknown')
      row['started_at'] = timestamp(record['start_date'])
      row['answered_at'] = timestamp(record['answer_time'])
      row['ended_at'] = timestamp(record['end_date'])
      row['bridge_time'] = timestamp(record['bridge_time'])
      row['total_duration_seconds'] = duration(record['call_sec'], record['call_minute'])
      row['talk_duration_seconds'] = duration(record['answer_sec'], record['answer_minute'])
      row['answer_delay_seconds'] = delay(row)
      row['termination'] = { 'NORMAL_CLEARING' => 'normal', 'UNALLOCATED_NUMBER' => 'unallocated_number' }
                           .fetch(row['hangup_reason'], 'unclassified')
      row
    end

    private

    def text(value)
      raw = value.to_s.strip
      return if ['', '-', 'N/A'].include?(raw)

      raw[0, 512]
    end

    def timestamp(value)
      raw = text(value)
      return unless raw

      format = raw.match?(/\A\d{4}-/) ? '%Y-%m-%d %H:%M:%S' : '%d-%m-%Y %H:%M:%S'
      parsed = DateTime.strptime(raw, format)
      return unless parsed.strftime(format) == raw && parsed.year.positive?

      @zone.local(parsed.year, parsed.month, parsed.day, parsed.hour, parsed.minute, parsed.second).iso8601
    rescue ArgumentError, TypeError
      nil
    end

    def duration(seconds, minutes)
      raw = text(seconds)
      return number(raw) if raw

      value = number(text(minutes))
      value * 60 if value
    end

    def number(value)
      return unless value && /\A\d+(?:\.\d+)?\z/.match?(value)

      parsed = Float(value)
      parsed if parsed.finite?
    end

    def delay(row)
      return unless row['status'] == 'answered' && row['started_at'] && row['answered_at']

      value = Time.iso8601(row['answered_at']) - Time.iso8601(row['started_at'])
      value if value >= 0
    end
  end
end
