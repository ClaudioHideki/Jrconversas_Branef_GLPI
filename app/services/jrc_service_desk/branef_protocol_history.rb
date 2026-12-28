# frozen_string_literal: true

class JrcServiceDesk::BranefProtocolHistory
  PAGE_SIZE = 50

  def initialize(cycle)
    @cycle = cycle
    @conversation = cycle.conversation
    @resolution = cycle.resolution
  end

  def call(after)
    rows = public_messages
    rows = rows.where('id > ?', JrcServiceDesk::Input.id(after)) if after
    page = rows.reorder(id: :asc).includes(:sender).limit(PAGE_SIZE + 1).to_a
    cursor = page[PAGE_SIZE - 1].id.to_s if page.size > PAGE_SIZE
    { protocol: @cycle.protocol, started_at: @cycle.created_at, closed_at: @cycle.closed_at,
      outcome: outcome, returned_at: @resolution.dig('n3_return', 'received_at'), next_after: cursor,
      messages: page.first(PAGE_SIZE).map { |message| present(message) } }
  end

  private

  def public_messages
    first = @cycle.first_message_id
    rows = @conversation.messages.where(account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
                                        private: false, message_type: [:incoming, :outgoing, :template], id: first..)
    following = @conversation.branef_attendances.where('first_message_id > ?', first).minimum(:first_message_id)
    rows = rows.where('id < ?', following) if following
    if @cycle.closed_at
      rows = rows.where(created_at: ..@cycle.closed_at)
      rows = rows.where(id: ..@cycle.last_message_id) if @cycle.last_message_id
    end
    rows.where("COALESCE(content_attributes ->> 'deleted', 'false') <> 'true'")
  end

  def present(message)
    role = if message.incoming?
             'customer'
           elsif message.sender_type == 'User' && message.content_attributes['jrc_flow_run_id'].blank? &&
                 message.content_attributes['nico_delegation'].blank?
             'team'
           else
             'automation'
           end
    { id: message.id, at: message.created_at, role: role, author: (message.sender&.name if role == 'team'), text: message.content }
  end

  def outcome
    return 'unconfirmed' if @cycle.protocol_link_state == 'unconfirmed'
    return 'n3_return' if @resolution['n3_return']
    return 'n3' if @resolution['n3_group_id'] && @cycle.state == 'confirmed'
    return 'inactivity' if @resolution['ura_completion_cause'] == 'ura_inactivity'
    return 'bot' if @resolution['ura_completion_cause'] == 'ura_faq_resolved'
    return 'planned' if @resolution['intent'] == 'plan' && @cycle.state == 'confirmed'
    return 'resolved' if @resolution['intent'] == 'resolve' && @cycle.state == 'confirmed'

    @cycle.closed_at ? 'closed' : 'active'
  end
end
