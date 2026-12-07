require 'rails_helper'

RSpec.describe Hodupbx::CallLogClient do
  let(:url) { 'https://pbx.example.test/hodupbx_api/v1.4/api/info/2026-12-01/2026-12-07/TENANT/callLog' }

  it 'pins the safe transport with TLS verification, no redirects and bounded timeouts' do
    response = double(code: '200')
    allow(response).to receive(:read_body).and_yield('{"status":"SUCCESS","data":[]}')
    allow(SsrfFilter).to receive(:post).and_yield(response)
    result = described_class.post(url, token: 'synthetic-token', extension: '2001')
    expect(result.code).to eq(200)
    expect(SsrfFilter).to have_received(:post).with(url, hash_including(max_redirects: 0,
      http_options: hash_including(verify_mode: OpenSSL::SSL::VERIFY_PEER, open_timeout: 3, read_timeout: 20)))
  end

  it 'rejects the whole response if the last streamed chunk exceeds the limit' do
    response = double(code: '200')
    allow(response).to receive(:read_body).and_yield('a' * described_class::MAX_BYTES).and_yield('b')
    allow(SsrfFilter).to receive(:post).and_yield(response)
    expect { described_class.post(url, token: 'synthetic-token', extension: '2001') }.to raise_error(Hodupbx::CallHistoryService::Error) do |error|
      expect(error.code).to eq(:response_too_large)
      expect(error.message).not_to include('synthetic-token')
    end
  end

  it 'does not send a tenant credential to loopback' do
    expect { described_class.post('https://127.0.0.1/', token: 'synthetic-token', extension: '2001') }
      .to raise_error(Hodupbx::CallHistoryService::Error) do |error|
        expect(error.code).to eq(:unsafe_origin)
        expect(error.cause).to be_nil
      end
  end
end
