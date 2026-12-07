require 'rails_helper'

RSpec.describe TelephonyReportJob do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:integration) do
    create(:telephony_integration, account: account, reports_enabled: true, history_enabled: false,
                                   report_extensions: [{ 'extension' => '2001', 'name' => 'One' }, { 'extension' => '2002', 'name' => 'Two' }])
  end
  let(:report) do
    TelephonyReport.create!(account: account, account_user: account.account_users.find_by!(user: admin),
                            fingerprint: integration.reports_fingerprint, expires_at: 1.day.from_now,
                            selection: { 'start_date' => '2026-12-01', 'end_date' => '2026-12-07', 'extensions' => %w[2001 2002] })
  end

  it 'keeps an extension failure separate from an empty successful extension' do
    report
    empty = instance_double(Hodupbx::CallHistoryService, call: { count: 0, calls: [] })
    failure = instance_double(Hodupbx::CallHistoryService)
    allow(failure).to receive(:call).and_raise(Hodupbx::CallHistoryService::Error.new('safe', code: :timeout))
    allow(Hodupbx::CallHistoryService).to receive(:new).with(hash_including(extension: '2001', purpose: :report)).and_return(empty)
    allow(Hodupbx::CallHistoryService).to receive(:new).with(hash_including(extension: '2002', purpose: :report)).and_return(failure)
    described_class.perform_now(report.id)
    expect(report.reload.state).to eq('partial')
    expect(report.result.fetch('coverage')).to include(hash_including('extension' => '2001', 'count' => 0, 'state' => 'complete'),
                                                     hash_including('extension' => '2002', 'state' => 'failed', 'error' => 'timeout'))
    expect(integration.reload.history_enabled?).to be(false)
  end

  it 'does not query the provider after access or configuration is revoked' do
    report
    report.account_user.update!(role: :agent)
    allow(Hodupbx::CallHistoryService).to receive(:new)
    described_class.perform_now(report.id)
    expect(report.reload.state).to eq('failed')
    expect(Hodupbx::CallHistoryService).not_to have_received(:new)
    expect(report.result).to eq({})
  end

  it 'refuses out-of-period data instead of reporting it under the requested period' do
    report
    invalid = instance_double(Hodupbx::CallHistoryService, call: { count: 1, calls: [{ 'started_at' => '2026-10-01T12:00:00Z' }] })
    allow(Hodupbx::CallHistoryService).to receive(:new).and_return(invalid)
    described_class.perform_now(report.id)
    expect(report.reload.state).to eq('failed')
    expect(report.result.fetch('rows')).to eq([])
    expect(report.result.fetch('coverage')).to all(include('error' => 'invalid_response'))
  end
end
