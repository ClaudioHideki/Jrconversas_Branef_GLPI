require 'minitest/autorun'
require 'date'
module Hodupbx; end
require_relative '../../app/services/hodupbx/call_history_service'

class TelephonyContractTest < Minitest::Test
  Integration = Struct.new(:cdr_base_url, :cdr_api_version, :tenant_type, :cdr_date_format)
  Response = Struct.new(:code) do
    def success?
      code == 200
    end
  end

  def test_iso_is_configurable_without_changing_legacy_default
    integration = Integration.new('https://pbx.example.test', 'v1.4', 'TENANT', 'dmy')
    service = Hodupbx::CallHistoryService.new(integration: integration, extension: '2001',
                                             start_date: Date.new(2026, 12, 1), end_date: Date.new(2026, 12, 7))
    assert_includes service.send(:endpoint), '/01-12-2026/07-12-2026/'
    integration.cdr_date_format = 'iso'
    assert_includes service.send(:endpoint), '/2026-12-01/2026-12-07/'
  end

  def test_error_contract_does_not_confuse_dates_and_credentials
    service = Hodupbx::CallHistoryService.allocate
    { 412 => :invalid_date_format, 602 => :invalid_credentials, 401 => :invalid_credentials,
      429 => :rate_limited, 503 => :provider_error }.each do |status, expected|
      error = assert_raises(Hodupbx::CallHistoryService::Error) do
        service.send(:validate_payload!, Response.new(status), { 'status' => 'ERROR' })
      end
      assert_equal expected, error.code
    end
    assert_nil service.send(:validate_payload!, Response.new(411), { 'message' => 'Requested Call Log Details Not Found.' })
    assert_raises(Hodupbx::CallHistoryService::Error) { service.send(:validate_payload!, Response.new(411), { 'message' => 'other' }) }
  end
end
