require 'minitest/autorun'
require_relative '../../app/services/hodupbx/report_metrics'

class TelephonyReportMetricsTest < Minitest::Test
  def test_rates_and_means_use_only_valid_denominators
    rows = [
      { 'extension' => '2001', 'direction' => 'inbound', 'status' => 'answered', 'talk_duration_seconds' => 40,
        'total_duration_seconds' => 50, 'answer_delay_seconds' => 10, 'hangup_reason' => 'NORMAL_CLEARING' },
      { 'extension' => '2001', 'direction' => 'outbound', 'status' => 'answered', 'talk_duration_seconds' => nil,
        'total_duration_seconds' => nil, 'answer_delay_seconds' => nil, 'hangup_reason' => 'NORMAL_CLEARING' },
      { 'extension' => '2002', 'direction' => 'local', 'status' => 'unanswered', 'talk_duration_seconds' => 0,
        'total_duration_seconds' => 4, 'hangup_reason' => 'UNALLOCATED_NUMBER' },
      { 'extension' => '2002', 'direction' => 'unknown', 'status' => 'unknown', 'talk_duration_seconds' => nil }
    ]
    result = Hodupbx::ReportMetrics.new(rows).call
    assert_equal 4, result['total']
    assert_nil result['unique_calls']
    assert_equal 50.0, result['answer_rate']
    assert_equal 100.0, result['inbound_answer_rate']
    assert_equal 1, result['tma_count']
    assert_equal 40.0, result['tma_seconds']
    assert_equal 27.0, result['average_duration_seconds']
    assert_equal 1, result['number_failures']
    assert_equal 2, result['by_extension'].size
    assert_equal 1, result['statuses']['unknown']
  end

  def test_empty_is_not_a_zero_rate
    result = Hodupbx::ReportMetrics.new([]).call
    assert_equal 0, result['total']
    assert_nil result['answer_rate']
    assert_nil result['inbound_answer_rate']
    assert_nil result['tma_seconds']
    assert_nil result['average_duration_seconds']
  end

  def test_two_legs_are_never_silently_counted_as_one_unique_call
    rows = %w[2001 2002].map { |extension| { 'id' => 'same', 'unique_id' => 'same', 'extension' => extension, 'status' => 'answered' } }
    result = Hodupbx::ReportMetrics.new(rows).call
    assert_equal 2, result['total']
    assert_nil result['unique_calls']
  end
end
