require 'minitest/autorun'
module Hodupbx; end
require_relative '../../app/services/hodupbx/report_metrics'
require_relative '../../app/services/hodupbx/report_export'

class TelephonyExportTest < Minitest::Test
  def setup
    rows = [{ 'extension' => '2001', 'name' => '=FORMULA()', 'caller_name' => '<script>test</script>',
              'status' => 'answered', 'total_duration_seconds' => 10, 'talk_duration_seconds' => 8 }]
    coverage = [{ 'extension' => '2001', 'name' => '=FORMULA()', 'state' => 'complete', 'count' => 1 },
                { 'extension' => '2002', 'name' => 'Synthetic', 'state' => 'failed', 'error' => 'timeout' }]
    view = Struct.new(:rows, :summary, :coverage).new(rows, Hodupbx::ReportMetrics.new(rows).call, coverage)
    report = Struct.new(:selection, :result, :state).new({ 'start_date' => '2026-12-01', 'end_date' => '2026-12-07' },
                                                       { 'fetched_at' => '2026-12-07T20:00:00Z', 'timezone' => 'UTC' }, 'partial')
    @export = Hodupbx::ReportExport.new(report: report, view: view, account_name: 'Synthetic account')
  end

  def test_html_escapes_provider_text_and_keeps_partial_query_visible
    html = @export.html
    assert_includes html, '&lt;script&gt;test&lt;/script&gt;'
    refute_includes html, '<script>'
    assert_includes html, 'partial'
    assert_includes html, 'timeout'
  end

  def test_csv_escapes_formula_prefix_and_includes_query_scope
    csv = @export.csv
    assert_includes csv, "'=FORMULA()"
    assert_includes csv, '2026-12-01'
    assert_includes csv, 'timeout'
  end

  def test_workbook_is_an_openxml_zip_with_seven_worksheets_and_no_formulas
    bytes = @export.xlsx
    assert_equal "PK\x03\x04".b, bytes[0, 4]
    assert_includes bytes, 'xl/worksheets/sheet7.xml'
    assert_includes bytes, 't="inlineStr"'
    refute_includes bytes, '<f>'
    assert_includes bytes, 'timeout'
  end
end
