# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Conversations::EventDataPresenter do
  let(:presenter) { described_class.new(conversation) }
  let(:conversation) { create(:conversation) }

  describe '#push_data' do
    let(:expected_data) do
      {
        additional_attributes: {},
        meta: {
          sender: conversation.contact.push_event_data,
          assignee: conversation.assigned_entity&.push_event_data,
          assignee_type: conversation.assignee_type,
          participant_ids: [],
          team: conversation.team&.push_event_data,
          hmac_verified: conversation.contact_inbox.hmac_verified
        },
        id: conversation.display_id,
        messages: [],
        labels: [],
        inbox_id: conversation.inbox_id,
        status: conversation.status,
        contact_inbox: conversation.contact_inbox,
        can_reply: conversation.can_reply?,
        channel: conversation.inbox.channel_type,
        timestamp: conversation.last_activity_at.to_i,
        snoozed_until: conversation.snoozed_until,
        custom_attributes: conversation.custom_attributes,
        first_reply_created_at: nil,
        contact_last_seen_at: conversation.contact_last_seen_at.to_i,
        agent_last_seen_at: conversation.agent_last_seen_at.to_i,
        created_at: conversation.created_at.to_i,
        updated_at: conversation.updated_at.to_f,
        waiting_since: conversation.waiting_since.to_i,
        priority: nil,
        unread_count: 0
      }
    end

    it 'returns push event payload' do
      # the exceptions are the values that would be added in enterprise edition.
      expect(presenter.push_data.except(:applied_sla, :sla_events)).to include(expected_data)
    end
  end

  describe 'Branef attendance protocol' do
    it 'preserves the escalation state without exposing the requester or remote identifiers in events' do
      with_modified_env(BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: conversation.account_id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: conversation.inbox_id.to_s) do
        create(:message, conversation: conversation, account: conversation.account, message_type: :incoming)
        attendance = conversation.branef_attendances.open.sole
        attendance.update!(state: 'confirmed', resolution: { 'n3_group_id' => 3, 'requester_email' => 'synthetic@example.org' })
        expect(presenter.push_data[:branef_resolution]).to include(n3_waiting: true, escalated: true)
        expect(presenter.push_data[:branef_resolution].keys).not_to include(:requester_email, :remote_id)
        attendance.update!(closed_at: Time.current)
        expect(presenter.push_data[:branef_resolution]).to include(n3_waiting: false, escalated: true)
        attendance.update!(resolution: attendance.resolution.merge('n3_return' => { 'status' => 5 }))
        expect(presenter.push_data[:branef_resolution]).to include(n3_waiting: false, escalated: true)
      end
    end

    it 'publishes the current cycle protocol after a new incoming message' do
      with_modified_env(BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: conversation.account_id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: conversation.inbox_id.to_s) do
        first = create(:message, conversation: conversation, account: conversation.account, message_type: :incoming)
        attendance = conversation.branef_attendances.open.sole
        expect(presenter.push_data[:branef_resolution]).to include(protocol: attendance.protocol, state: 'open')
        attendance.update!(closed_at: Time.current, state: 'closed')
        second = create(:message, conversation: conversation, account: conversation.account, message_type: :incoming)
        expect(presenter.push_data[:branef_resolution]).to include(protocol: "JRC-#{conversation.display_id}-#{second.id}")
        expect(presenter.push_data[:branef_resolution][:protocol]).not_to eq("JRC-#{conversation.display_id}-#{first.id}")
      end
    end

    it 'does not add Branef data to another inbox' do
      with_modified_env(BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: conversation.account_id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: '0') do
        expect(presenter.push_data).not_to have_key(:branef_resolution)
      end
    end
  end

  describe '#webhook_data' do
    it 'includes account details for webhook consumers' do
      expect(presenter.webhook_data[:account]).to eq(conversation.account.webhook_data)
    end

    it 'normalizes hard-break backslashes in message content' do
      message = create(:message, conversation: conversation, account: conversation.account,
                                 message_type: :outgoing, content: "Hello\\\nWorld")
      data = presenter.webhook_data
      webhook_message = data[:messages].first

      expect(webhook_message).to be_present
      expect(webhook_message[:content]).to eq("Hello\nWorld")
      expect(webhook_message[:id]).to eq(message.id)
    end

    it 'preserves normal newlines in message content' do
      create(:message, conversation: conversation, account: conversation.account,
                       message_type: :outgoing, content: "Line one\n\nLine two")
      webhook_message = presenter.webhook_data[:messages].first

      expect(webhook_message[:content]).to eq("Line one\n\nLine two")
    end

    it 'returns empty messages when conversation has no chat messages' do
      expect(presenter.webhook_data[:messages]).to eq([])
    end
  end
end
