# frozen_string_literal: true

module IntakeSingleThreadCases
  def test_single_thread_reentry_reuses_latest_conversation_even_when_older_rows_are_updated_last
    @inbox.update!(lock_to_single_conversation: true)
    link = @conversation.contact_inbox.reload
    latest = Conversation.create!(account: @account, inbox: @inbox, contact: @conversation.contact, contact_inbox: link, status: :resolved)
    @conversation.resolved!
    builder = ConversationBuilder.new(params: { status: 'pending' }, contact_inbox: link)
    2.times { assert_equal latest.id, builder.perform.id }
    assert_equal 2, link.conversations.count
    assert latest.reload.resolved?
  end

  def test_single_thread_lookup_preserves_active_human_ownership
    @inbox.update!(lock_to_single_conversation: true)
    @conversation.update!(status: :open, assignee: @user)
    found = ConversationBuilder.new(params: { status: 'pending' }, contact_inbox: @conversation.contact_inbox.reload).perform
    assert_equal @conversation.id, found.id
    assert found.open?
    assert_equal @user.id, found.assignee_id
  end
end
