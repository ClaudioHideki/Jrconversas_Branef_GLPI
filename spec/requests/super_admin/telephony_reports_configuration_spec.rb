require 'rails_helper'

RSpec.describe 'Super Admin telephony report configuration', type: :request do
  let(:staff) { create(:super_admin) }
  let(:account) { create(:account) }
  let(:integration) { create(:telephony_integration, account: account, history_enabled: false) }
  let(:path) { "/super_admin/telephony_integration?account_id=#{account.id}" }

  before do
    integration
    sign_in staff, scope: :super_admin
  end

  it 'enables reporting without SIP or individual history and preserves a blank token' do
    patch path, params: { telephony_integration: { reports_enabled: '1', cdr_date_format: 'iso',
      cdr_timezone: 'America/Sao_Paulo', cdr_token: '',
      report_extensions_csv: "extension,name,department,user_id\n2001,Synthetic operator,,\n" } }
    expect(response).to have_http_status(:found)
    expect(integration.reload).to have_attributes(reports_enabled: true, history_enabled: false, cdr_date_format: 'iso')
    expect(integration.cdr_token).to eq('protected-tenant-token')
    expect(account.sip_credentials.count).to eq(0)
    expect(integration.read_attribute_before_type_cast(:cdr_token)).not_to include('protected-tenant-token')
    expect(response.body).not_to include('protected-tenant-token')
  end

  it 'rejects a historical extension linked to a user from another account' do
    other_user = create(:user)
    patch path, params: { telephony_integration: { reports_enabled: '1',
      report_extensions_csv: "extension,name,department,user_id\n2001,Synthetic operator,,#{other_user.id}\n" } }
    expect(integration.reload.reports_enabled?).to be(false)
    expect(integration.report_extensions).to eq([])
  end

  it 'rejects credentials embedded in a base URL before making a request' do
    patch path, params: { telephony_integration: { cdr_base_url: 'https://user:pass@pbx.example.test' } }
    expect(integration.reload.cdr_base_url).to eq('https://portal-cloud.jrcpabx.com.br')
  end

  it 'does not let an account administrator edit the tenant secret' do
    sign_out :super_admin
    agent = create(:user, account: account, role: :administrator)
    sign_in agent, scope: :user
    patch path, params: { telephony_integration: { cdr_token: 'unauthorized-synthetic-value' } }
    expect(response).to have_http_status(:found)
    expect(integration.reload.cdr_token).to eq('protected-tenant-token')
  end
end
