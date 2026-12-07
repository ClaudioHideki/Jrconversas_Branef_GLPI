require 'rails_helper'

RSpec.describe 'Tenant telephony reports', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:member) { account.account_users.find_by!(user: admin) }
  let(:integration) do
    create(:telephony_integration, account: account, history_enabled: false, reports_enabled: true, cdr_date_format: 'iso',
                                   report_extensions: [{ 'extension' => '2001', 'name' => 'Synthetic operator', 'user_id' => admin.id.to_s }])
  end
  let(:path) { "/api/v1/accounts/#{account.id}/telephony_reports" }
  let(:headers) { admin.create_new_auth_token }
  let(:selection) { { start_date: '2026-12-01', end_date: '2026-12-07', extensions: ['2001'] } }
  let(:snapshot) do
    TelephonyReport.create!(account: account, account_user: member, fingerprint: integration.reports_fingerprint,
                            selection: selection, state: 'complete', expires_at: 1.day.from_now,
                            result: { 'rows' => [{ 'extension' => '2001', 'name' => 'Synthetic operator', 'status' => 'answered' }],
                                      'coverage' => [{ 'extension' => '2001', 'state' => 'complete', 'count' => 1 }] })
  end

  before do
    integration
    allow(TelephonyReportJob).to receive(:perform_later)
  end

  it 'exposes only authorized extension metadata, never the tenant token' do
    get "#{path}/configuration", headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['extensions'].first).to eq('extension' => '2001', 'name' => 'Synthetic operator')
    expect(response.body).not_to include(integration.cdr_token, 'cdr_token', 'password', 'user_id')
    expect(integration.reload.history_enabled?).to be(false)
  end

  it 'preserves the configuration fingerprint across a PostgreSQL JSONB round trip' do
    fingerprint = integration.reports_fingerprint
    expect(integration.reload.reports_fingerprint).to eq(fingerprint)
    integration.report_extensions = integration.report_extensions.map { |row| row.to_a.reverse.to_h }
    expect(integration.reports_fingerprint).to eq(fingerprint)
  end

  it 'enqueues one query for concurrent-equivalent requests and does not use SIP credentials' do
    2.times { post path, headers: headers, params: selection, as: :json }
    expect(response).to have_http_status(:accepted)
    expect(TelephonyReport.where(account: account).count).to eq(1)
    expect(TelephonyReportJob).to have_received(:perform_later).once
    expect(account.sip_credentials.count).to eq(0)
  end

  it 'rejects arbitrary extensions and invalid periods before starting a job' do
    post path, headers: headers, params: selection.merge(extensions: ['9999']), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    post path, headers: headers, params: selection.merge(end_date: '2027-02-01'), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(TelephonyReportJob).not_to have_received(:perform_later)
  end

  it 'schedules snapshot expiration independently of successful generation' do
    expect do
      post path, headers: headers, params: selection, as: :json
    end.to have_enqueued_job(TelephonyReportJob).with(kind_of(Integer), 'expire')
  end

  it 'denies agents including direct snapshot and export requests' do
    agent = create(:user, account: account, role: :agent)
    agent_headers = agent.create_new_auth_token
    get "#{path}/configuration", headers: agent_headers
    expect(response).to have_http_status(:forbidden)
    get "#{path}/#{snapshot.id}", headers: agent_headers
    expect(response).to have_http_status(:forbidden)
    get "#{path}/#{snapshot.id}/export", headers: agent_headers, params: { file_type: 'csv' }
    expect(response).to have_http_status(:forbidden)
  end

  it 'scopes snapshots to the authenticated account' do
    other = create(:account)
    stranger = create(:user, account: other, role: :administrator)
    create(:telephony_integration, account: other, reports_enabled: true,
                                   report_extensions: [{ 'extension' => '3001', 'name' => 'Other synthetic account' }])
    get "/api/v1/accounts/#{other.id}/telephony_reports/#{snapshot.id}", headers: stranger.create_new_auth_token
    expect(response).to have_http_status(:not_found)
  end

  it 'invalidates all result and export access after configuration or feature changes' do
    id = snapshot.id
    integration.update!(cdr_token: 'rotated-synthetic-value')
    get "#{path}/#{id}", headers: headers
    expect(response).to have_http_status(:not_found)
    get "#{path}/#{id}/export", headers: headers, params: { file_type: 'xlsx' }
    expect(response).to have_http_status(:not_found)
    integration.update!(reports_enabled: false)
    get "#{path}/configuration", headers: headers
    expect(response).to have_http_status(:forbidden)
  end

  it 'uses the same filters in cards, details and downloads' do
    get "#{path}/#{snapshot.id}", headers: headers, params: { status: 'unanswered' }
    expect(response.parsed_body).to include('count' => 0, 'calls' => [])
    expect(response.parsed_body.dig('summary', 'total')).to eq(0)
    get "#{path}/#{snapshot.id}/export", headers: headers, params: { status: 'unanswered', file_type: 'csv' }
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('Synthetic operator')
    expect(response.headers['Cache-Control']).to include('no-store')
  end
end
