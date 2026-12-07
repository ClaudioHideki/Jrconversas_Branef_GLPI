require 'minitest/autorun'
require 'time'
require_relative '../../app/services/hodupbx/report_normalizer'

class TelephonyReportNormalizerTest < Minitest::Test
  class Zone
    def local(*parts)
      Time.utc(*parts)
    end
  end

  def test_unknown_values_missing_durations_and_sentinels_remain_unavailable
    row = Hodupbx::ReportNormalizer.new(zone: Zone.new).call(
      { 'call_status' => 'new-status', 'call_direction' => 'new-direction', 'answer_sec' => '-',
        'call_sec' => 'broken', 'start_date' => '00-00-0000 00:00:00', 'answer_time' => '0000-00-00 00:00:00' }, '2001'
    )
    assert_equal 'unknown', row['status']
    assert_equal 'new-status', row['status_original']
    assert_nil row['started_at']
    assert_nil row['talk_duration_seconds']
    assert_nil row['total_duration_seconds']
    assert_nil row['answer_delay_seconds']
    refute row.key?('recording_url')
  end

  def test_iso_and_legacy_dates_and_exact_nonnegative_durations
    row = Hodupbx::ReportNormalizer.new(zone: Zone.new).call(
      { 'call_status' => 'Answered', 'call_direction' => 'LOCAL', 'start_date' => '2026-12-01 10:00:00',
        'answer_time' => '01-12-2026 10:00:05', 'call_sec' => '12', 'answer_sec' => '7',
        'hangup_reason' => 'UNALLOCATED_NUMBER', 'hangup_by' => 'CALLER' }, '2001'
    )
    assert_equal 5, row['answer_delay_seconds']
    assert_equal 'answered', row['status']
    assert_equal 'local', row['direction']
    assert_equal 7, row['talk_duration_seconds']
    assert_equal 'unallocated_number', row['termination']
  end

  def test_invalid_and_negative_times_do_not_create_an_average
    row = Hodupbx::ReportNormalizer.new(zone: Zone.new).call(
      { 'start_date' => '2026-02-31 10:00:00', 'answer_sec' => '-4', 'call_minute' => 'nonsense' }, '2001'
    )
    assert_nil row['started_at']
    assert_nil row['talk_duration_seconds']
    assert_nil row['total_duration_seconds']
  end
end
