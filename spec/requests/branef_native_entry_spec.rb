require 'rails_helper'

RSpec.describe 'Branef direct WhatsApp Cloud entries', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:channel) { create(:channel_whatsapp, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false) }
  let(:inbox) { channel.inbox }
  let(:entry) { JrcServiceDesk::Intake::NativeEntryProtocol }
  let(:source) { "wamid.#{SecureRandom.uuid}" }
  let(:secret) { SecureRandom.hex(32) }
  let(:contact_id) { '15550100001' }
  let(:provider_message) { { id: source, from: contact_id, timestamp: Time.current.to_i.to_s, type: 'text', text: { body: 'Synthetic entry' } } }
  let(:event) do
    { object: 'whatsapp_business_account', entry: [{ changes: [{ field: 'messages', value: {
      metadata: { display_phone_number: channel.phone_number.delete_prefix('+'), phone_number_id: channel.provider_config.fetch('phone_number_id') },
      contacts: [{ wa_id: contact_id, profile: { name: 'Test' } }], messages: [provider_message]
    } }] }] }
  end

  around do |example|
    with_modified_env(BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: nil, BRANEF_GLPI_RESOLUTION_INBOX_IDS: nil,
                      BRANEF_URA_PROTOCOL_SCOPE: nil, JRC_BROKER_ENABLED: 'false') { example.run }
  end

  before do
    ENV['BRANEF_GLPI_RESOLUTION_ACCOUNT_ID'] = inbox.account_id.to_s
    ENV['BRANEF_GLPI_RESOLUTION_INBOX_IDS'] = inbox.id.to_s
    ENV['BRANEF_URA_PROTOCOL_SCOPE'] = "#{inbox.account_id}/#{inbox.id}"
    channel.update_column(:provider_config, channel.provider_config.merge('app_secret' => secret))
    allow(Webhooks::WhatsappEventsJob).to receive(:perform_later) { |*args| Webhooks::WhatsappEventsJob.perform_now(*args) }
  end

  def submit_event(signature: true)
    body = event.to_json
    headers = { 'CONTENT_TYPE' => 'application/json' }
    headers['X-Hub-Signature-256'] = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, body)}" if signature
    post "/webhooks/whatsapp/#{channel.phone_number}", params: body, headers: headers
  end

  it 'admits one original from the signed webhook and exposes the same protocol without any Broker' do
    2.times { submit_event }
    expect(response).to have_http_status(:ok)
    first = inbox.messages.incoming.find_by!(source_id: source)
    conversation = first.conversation
    attendance = conversation.branef_attendances.open.sole
    expect(entry.admit(conversation, first)).to eq(attendance.protocol)
    expect(entry.current?(conversation, attendance.protocol)).to be(true)
    provider_message[:id] = "wamid.#{SecureRandom.uuid}"
    submit_event
    second = inbox.messages.incoming.find_by!(source_id: provider_message[:id])
    expect(entry.inputs_after(conversation, first.id)).to contain_exactly(second)
    expect(entry.admit(conversation, second)).to be_nil
    expect(conversation.branef_attendances.count).to eq(1)
    conversation.contact_inbox.update!(source_id: 'synthetic-new-destination')
    expect(entry.current?(conversation.reload, attendance.protocol)).to be(false)
  end

  it 'rejects an unsigned HTTP event and an incoming API message carrying claimed origin fields' do
    event[:verified_cloud_channel_id] = channel.id
    submit_event(signature: false)
    expect(response).to have_http_status(:unauthorized)
    expect(inbox.messages.incoming).to be_empty
    submit_event
    first = inbox.messages.incoming.find_by!(source_id: source)
    fake = first.conversation.messages.create!(account: inbox.account, inbox: inbox, sender: first.sender, message_type: :incoming,
                                               source_id: "wamid.#{SecureRandom.uuid}", content: 'Synthetic',
                                               content_attributes: { verified_cloud_channel_id: channel.id })
    expect(entry.incoming?(first.conversation, fake)).to be(false)
    expect(entry.inputs_after(first.conversation, first.id)).to be_empty
  end

  it 'starts a new episode on a fresh signed original after closure and preserves subsequent human intervention' do
    inbox.update!(lock_to_single_conversation: true)
    submit_event
    first = inbox.messages.incoming.find_by!(source_id: source)
    conversation = first.conversation
    first_protocol = entry.admit(conversation, first)
    team = create(:team, account: inbox.account)
    conversation.update!(team: team)
    conversation.resolved!
    prior = conversation.branef_attendances.last
    expect(prior.resolution.dig('closed_control', 'team_id')).to eq(team.id)
    provider_message[:id] = "wamid.#{SecureRandom.uuid}"
    provider_message[:timestamp] = (prior.closed_at.to_i - 60).to_s
    submit_event
    expect(conversation.reload).to be_resolved
    expect(conversation.branef_attendances.open).to be_empty

    travel_to(prior.closed_at + 2.seconds) do
      provider_message.merge!(id: "wamid.#{SecureRandom.uuid}", timestamp: Time.current.to_i.to_s)
      submit_event
      opened = inbox.messages.incoming.find_by!(source_id: provider_message[:id])
      expect(conversation.reload).to be_pending
      expect(conversation.team_id).to be_nil
      expect(entry.admit(conversation, opened)).to eq(conversation.branef_attendances.open.sole.protocol)
      expect(entry.current?(conversation, first_protocol)).to be(false)
      conversation.update!(team: team, status: :resolved)
      conversation.update!(team: nil)
    end
    travel_to(prior.closed_at + 4.seconds) do
      provider_message.merge!(id: "wamid.#{SecureRandom.uuid}", timestamp: Time.current.to_i.to_s)
      submit_event
      expect(conversation.reload).to be_resolved
      expect(conversation.branef_attendances.open).to be_empty
    end
  end
end
