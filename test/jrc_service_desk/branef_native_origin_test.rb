# frozen_string_literal: true

require 'minitest/autorun'

module JrcServiceDesk
  module Intake; end
end

require_relative '../../app/services/jrc_service_desk/intake/native_entry_protocol'

class BranefNativeOriginTest < Minitest::Test
  Entry = JrcServiceDesk::Intake::NativeEntryProtocol

  def setup
    @channel = Struct.new(:id, :provider, :provider_config).new(11, 'whatsapp_cloud', { 'phone_number_id' => 'route-a' })
    @message = { id: 'wamid.synthetic', type: 'text', timestamp: '1670000000' }
    @change = { field: 'messages', value: { metadata: { phone_number_id: 'route-a' }, messages: [@message] } }
    @event = { object: 'whatsapp_business_account', entry: [{ changes: [@change] }] }
  end

  def test_origin_uses_the_verified_channel_bound_to_the_actual_cloud_message
    assert_equal Time.at(1_670_000_000).utc, Entry.provider_time(@event, @channel, 11, @message[:id])
    assert_nil Entry.provider_time(@event, @channel, nil, @message[:id])
    assert_nil Entry.provider_time(@event, @channel, 12, @message[:id])
    assert_nil Entry.provider_time(@event, @channel, 11, 'another-message')
    @change[:value][:metadata][:phone_number_id] = 'another-route'
    assert_nil Entry.provider_time(@event, @channel, 11, @message[:id])
  end

  def test_status_echo_unsupported_or_undated_message_cannot_become_a_customer_turn
    @change[:field] = 'smb_message_echoes'
    assert_nil Entry.provider_time(@event, @channel, 11, @message[:id])
    @change[:field] = 'messages'
    @message[:type] = 'unsupported'
    assert_nil Entry.provider_time(@event, @channel, 11, @message[:id])
    @message[:type] = 'text'
    @message[:timestamp] = 'unknown'
    assert_nil Entry.provider_time(@event, @channel, 11, @message[:id])
  end
end
