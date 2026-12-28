require 'rails_helper'

describe ConversationFinder do
  subject(:conversation_finder) { described_class.new(user_1, params) }

  let!(:account) { create(:account) }
  let!(:user_1) { create(:user, account: account) }
  let!(:user_2) { create(:user, account: account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let!(:inbox) { create(:inbox, account: account, enable_auto_assignment: false) }
  let!(:contact_inbox) { create(:contact_inbox, inbox: inbox, source_id: 'testing_source_id') }
  let!(:restricted_inbox) { create(:inbox, account: account) }

  before do
    create(:inbox_member, user: user_1, inbox: inbox)
    create(:inbox_member, user: user_2, inbox: inbox)
    create(:conversation, account: account, inbox: inbox, assignee: user_1)
    create(:conversation, account: account, inbox: inbox, assignee: user_1)
    create(:conversation, account: account, inbox: inbox, assignee: user_1, status: 'resolved')
    create(:conversation, account: account, inbox: inbox, assignee: user_2, contact_inbox: contact_inbox)
    # unassigned conversation
    create(:conversation, account: account, inbox: inbox)
    Current.account = account
  end

  describe 'Branef handling filter' do
    it 'distinguishes waiting customers from agents who have replied' do
      with_modified_env BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: account.id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: inbox.id.to_s do
        chat = create(:conversation, account: account, inbox: inbox, status: :open, assignee: user_1)
        ids = lambda do |key|
          described_class.new(admin, { status: 'all', handling: key }).perform[:conversations].map(&:id)
        end
        chat.update!(waiting_since: Time.current)
        expect(ids.call('needs_reply')).to include(chat.id)
        expect(ids.call('in_service')).not_to include(chat.id)
        chat.update!(waiting_since: nil)
        expect(ids.call('in_service')).to include(chat.id)
        expect(ids.call('active')).to include(chat.id)
        chat.resolved!
        expect(ids.call('active')).not_to include(chat.id)
      end
    end

    it 'filters before pagination and keeps the administrative and inbox scope' do
      with_modified_env BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: account.id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: inbox.id.to_s,
                        CONVERSATION_RESULTS_PER_PAGE: '1' do
        older = create(:conversation, account: account, inbox: inbox, status: :pending, assignee: nil,
                                      last_activity_at: 3.minutes.ago)
        newer = create(:conversation, account: account, inbox: inbox, status: :pending, assignee: nil,
                                      last_activity_at: 2.minutes.ago)
        create(:conversation, account: account, inbox: restricted_inbox, status: :pending, assignee: nil)
        filters = { handling: 'bot', status: 'all' }

        expect(described_class.new(admin, filters).perform[:conversations].map(&:id)).to eq([newer.id])
        expect(described_class.new(admin, filters.merge(page: 2)).perform[:conversations].map(&:id)).to eq([older.id])
        expect(described_class.new(user_1, filters).perform[:conversations]).to be_empty
        shared = filters.merge(branef_workspace: 'true', workspace_inbox_ids: [inbox.id], assignee_type: 'mine_or_shared')
        with_modified_env BRANEF_JRC_SUPPORT_TEAM_IDS: '1' do
          expect(described_class.new(user_1, shared).perform[:conversations].map(&:id)).to eq([newer.id])
          expect(described_class.new(user_1, shared.merge(handling: 'human')).perform[:conversations].length).to eq(1)
          expect(described_class.new(user_1, shared.merge(handling: 'waiting')).perform[:conversations].length).to eq(1)
        end
        expect(described_class.new(admin, filters.merge(handling: 'human')).perform[:count][:all_count]).to eq(3)
      end
    end
  end


  describe 'Branef workspace pagination' do
    it 'counts the selected inbox and returns 25 and 1 rows to administrators' do
      create_list(:conversation, 21, account: account, inbox: inbox, last_activity_at: 5.minutes.ago)
      create(:conversation, account: account, inbox: restricted_inbox)
      params = { branef_workspace: 'true', workspace_inbox_ids: [inbox.id], status: 'all', assignee_type: 'all' }

      with_modified_env BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: account.id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: inbox.id.to_s,
                        CONVERSATION_RESULTS_PER_PAGE: '25' do
        first = described_class.new(admin, params).perform
        second = described_class.new(admin, params.merge(page: 2)).perform
        expect(first[:count]).to include(workspace_total: 26, workspace_has_more: true)
        expect(second[:count]).to include(workspace_total: 26, workspace_has_more: false)
        expect(first[:conversations].size).to eq(25)
        expect(second[:conversations].size).to eq(1)
        expect(first[:conversations].ids & second[:conversations].ids).to be_empty
      end
    end

    it 'counts and paginates only the authorized agent list even if asked for all assignees' do
      params = { branef_workspace: 'true', status: 'all', assignee_type: 'all' }

      with_modified_env BRANEF_GLPI_RESOLUTION_ACCOUNT_ID: account.id.to_s,
                        BRANEF_GLPI_RESOLUTION_INBOX_IDS: inbox.id.to_s,
                        CONVERSATION_RESULTS_PER_PAGE: '2' do
        first = described_class.new(user_1, params).perform
        second = described_class.new(user_1, params.merge(page: 2)).perform
        expect(first[:count]).to include(workspace_total: 3, workspace_has_more: true)
        expect(second[:count]).to include(workspace_total: 3, workspace_has_more: false)
        expect(first[:conversations].size).to eq(2)
        expect(second[:conversations].size).to eq(1)
        expect((first[:conversations].to_a + second[:conversations].to_a).map(&:assignee_id).uniq).to eq([user_1.id])
        expect(described_class.new(user_1, params.except(:branef_workspace)).perform[:count][:all_count]).to eq(5)
      end
    end
  end

  describe '#perform' do
    context 'with status' do
      let(:params) { { status: 'open', assignee_type: 'me' } }

      it 'filter conversations by status' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 2
      end
    end

    context 'with inbox' do
      let!(:restricted_conversation) { create(:conversation, account: account, inbox_id: restricted_inbox.id) }

      it 'returns conversation from any inbox if its admin' do
        params = { inbox_id: restricted_inbox.id }
        result = described_class.new(admin, params).perform

        expect(result[:conversations].map(&:id)).to include(restricted_conversation.id)
      end

      it 'returns conversation from inbox if agent is its member' do
        params = { inbox_id: restricted_inbox.id }
        create(:inbox_member, user: user_1, inbox: restricted_inbox)
        result = described_class.new(user_1, params).perform

        expect(result[:conversations].map(&:id)).to include(restricted_conversation.id)
      end

      it 'does not return conversations from inboxes where agent is not a member' do
        params = { inbox_id: restricted_inbox.id }
        result = described_class.new(user_1, params).perform

        expect(result[:conversations].map(&:id)).not_to include(restricted_conversation.id)
      end

      it 'returns only the conversations from the inbox if inbox_id filter is passed' do
        conversation = create(:conversation, account: account, inbox_id: inbox.id)
        params = { inbox_id: restricted_inbox.id }
        result = described_class.new(admin, params).perform

        conversation_ids = result[:conversations].map(&:id)
        expect(conversation_ids).not_to include(conversation.id)
        expect(conversation_ids).to include(restricted_conversation.id)
      end
    end

    context 'with active status' do
      let(:params) { { status: 'active', assignee_type: 'all' } }
      let!(:pending_conversation) do
        create(:conversation, account: account, inbox: inbox, status: :pending, last_activity_at: 9.minutes.from_now)
      end
      let!(:snoozed_conversation) do
        create(:conversation, account: account, inbox: inbox, status: :snoozed, last_activity_at: 19.minutes.from_now)
      end

      it 'includes open and pending conversations and counts only those states' do
        result = conversation_finder.perform

        expect(result[:conversations].map(&:status)).to match_array(%w[open open open open pending])
        expect(result[:conversations].map(&:id)).to include(pending_conversation.id)
        expect(result[:conversations].map(&:id)).not_to include(snoozed_conversation.id)
        expect(result[:count]).to eq(mine_count: 2, assigned_count: 3, unassigned_count: 2, all_count: 5)
        expect(conversation_finder.perform_meta_only[:count]).to eq(result[:count])
      end

      it 'filters states before pagination so closed conversations cannot hide active ones' do
        latest_open = create(:conversation, account: account, inbox: inbox, last_activity_at: 10.minutes.from_now)
        create(:conversation, account: account, inbox: inbox, status: :resolved, last_activity_at: 20.minutes.from_now)

        with_modified_env CONVERSATION_RESULTS_PER_PAGE: '2' do
          result = conversation_finder.perform
          expect(result[:conversations].map(&:id)).to eq([latest_open.id, pending_conversation.id])
          expect(result[:count][:all_count]).to eq(6)
          second_page = described_class.new(user_1, params.merge(page: 2)).perform
          expect(second_page[:conversations].size).to eq(2)
          expect(second_page[:conversations].map(&:id)).not_to include(latest_open.id, pending_conversation.id)
        end
      end

      it 'preserves inbox permissions and account isolation for pending conversations' do
        restricted_pending = create(:conversation, account: account, inbox: restricted_inbox, status: :pending)
        foreign_pending = create(:conversation, status: :pending)

        result = conversation_finder.perform
        expect(result[:conversations].map(&:id)).not_to include(restricted_pending.id, foreign_pending.id)
        expect(result[:count][:all_count]).to eq(5)
      end

      it 'keeps the mine filter limited to the current assignee' do
        assigned_pending = create(:conversation, account: account, inbox: inbox, status: :pending, assignee: user_1)

        result = described_class.new(user_1, params.merge(assignee_type: 'me')).perform
        expect(result[:conversations].map(&:id)).to include(assigned_pending.id)
        expect(result[:conversations].map(&:id)).not_to include(pending_conversation.id)
        expect(result[:conversations].size).to eq(3)
      end
    end

    context 'with assignee_type all' do
      let(:params) { { assignee_type: 'all' } }

      it 'filter conversations by assignee type all' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 4
      end
    end

    context 'with assignee_type unassigned' do
      let(:params) { { assignee_type: 'unassigned' } }

      it 'filter conversations by assignee type unassigned' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 1
      end
    end

    context 'with status all' do
      let(:params) { { status: 'all' } }

      it 'returns all conversations' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 5
      end
    end

    context 'with unread sort' do
      let(:params) { { status: 'open', sort_by: 'unread' } }

      it 'returns all conversations matching the selected status with the highest unread count first' do
        most_unread_conversation = create(:conversation, account: account, inbox: inbox,
                                                         agent_last_seen_at: 1.hour.ago)
        unread_conversation = create(:conversation, account: account, inbox: inbox,
                                                    agent_last_seen_at: 1.hour.ago)
        read_conversation = create(:conversation, account: account, inbox: inbox,
                                                  agent_last_seen_at: 1.minute.from_now)
        resolved_unread_conversation = create(:conversation, account: account, inbox: inbox, status: 'resolved',
                                                             agent_last_seen_at: 1.hour.ago)

        [most_unread_conversation, unread_conversation, read_conversation, resolved_unread_conversation].each do |conversation|
          create(:message, account: account, inbox: inbox, conversation: conversation,
                           message_type: :incoming, created_at: 5.minutes.ago)
        end
        create(:message, account: account, inbox: inbox, conversation: most_unread_conversation,
                         message_type: :incoming, created_at: 4.minutes.ago)
        resolved_unread_conversation.update!(status: 'resolved')
        read_conversation.update!(last_activity_at: 1.minute.from_now)
        unread_conversation.update!(last_activity_at: 2.minutes.from_now)

        result = conversation_finder.perform
        conversation_ids = result[:conversations].map(&:id)

        expect(conversation_ids).to include(most_unread_conversation.id, unread_conversation.id, read_conversation.id)
        expect(conversation_ids).not_to include(resolved_unread_conversation.id)
        expect(conversation_ids.index(most_unread_conversation.id)).to be < conversation_ids.index(unread_conversation.id)
        expect(conversation_ids.index(unread_conversation.id)).to be < conversation_ids.index(read_conversation.id)
      end

      it 'includes private incoming messages in unread counts used for ordering' do
        private_unread_conversation = create(:conversation, account: account, inbox: inbox,
                                                            agent_last_seen_at: 1.hour.ago)
        unread_conversation = create(:conversation, account: account, inbox: inbox,
                                                    agent_last_seen_at: 1.hour.ago)
        read_conversation = create(:conversation, account: account, inbox: inbox,
                                                  agent_last_seen_at: 1.minute.from_now)

        2.times do
          create(:message, account: account, inbox: inbox, conversation: private_unread_conversation,
                           message_type: :incoming, private: true, created_at: 5.minutes.ago)
        end
        create(:message, account: account, inbox: inbox, conversation: unread_conversation,
                         message_type: :incoming, created_at: 5.minutes.ago)
        create(:message, account: account, inbox: inbox, conversation: read_conversation,
                         message_type: :incoming, created_at: 5.minutes.ago)
        private_unread_conversation.update!(last_activity_at: 10.minutes.ago)
        unread_conversation.update!(last_activity_at: 2.minutes.from_now)
        read_conversation.update!(last_activity_at: 1.minute.from_now)

        result = conversation_finder.perform
        conversation_ids = result[:conversations].map(&:id)

        expect(private_unread_conversation.unread_incoming_messages.count).to eq 2
        expect(conversation_ids.index(private_unread_conversation.id)).to be < conversation_ids.index(unread_conversation.id)
        expect(conversation_ids.index(unread_conversation.id)).to be < conversation_ids.index(read_conversation.id)
      end
    end

    context 'with assignee_type assigned' do
      let(:params) { { assignee_type: 'assigned' } }

      it 'filter conversations by assignee type assigned' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 3
      end

      it 'returns the correct meta' do
        result = conversation_finder.perform
        expect(result[:count]).to eq({
                                       mine_count: 2,
                                       assigned_count: 3,
                                       unassigned_count: 1,
                                       all_count: 4
                                     })
      end
    end

    context 'with team' do
      let(:team) { create(:team, account: account) }
      let(:params) { { team_id: team.id } }

      it 'filter conversations by team' do
        create(:conversation, account: account, inbox: inbox, team: team)
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 1
      end
    end

    context 'with labels' do
      let(:params) { { labels: ['resolved'] } }

      it 'filter conversations by labels' do
        conversation = inbox.conversations.first
        conversation.update_labels('resolved')

        result = conversation_finder.perform
        expect(result[:conversations].length).to be 1
      end
    end

    context 'with source_id' do
      let(:params) { { source_id: 'testing_source_id' } }

      it 'filter conversations by source id' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 1
      end
    end

    context 'without source' do
      let(:params) { {} }

      it 'returns conversations with any source' do
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 4
      end
    end

    context 'with updated_within' do
      let(:params) { { updated_within: 20, assignee_type: 'unassigned', sort_by: 'created_at_asc' } }

      it 'filters based on params, sort order but returns all conversations without pagination with in time range' do
        # value of updated_within is in seconds
        # write spec based on that
        conversations = create_list(:conversation, 50, account: account,
                                                       inbox: inbox, assignee: nil,
                                                       updated_at: Time.now.utc - 30.seconds,
                                                       created_at: Time.now.utc - 30.seconds)
        # update updated_at of 27 conversations to be with in 20 seconds
        conversations[0..27].each do |conversation|
          conversation.update(updated_at: Time.now.utc - 10.seconds)
        end
        result = conversation_finder.perform
        # pagination is not applied
        # filters are applied
        # modified conversations + 1 conversation created during set up
        expect(result[:conversations].length).to be 29
        # ensure that the conversations are sorted by created_at
        expect(result[:conversations].first.created_at).to be < result[:conversations].last.created_at
      end
    end

    context 'with pagination' do
      let(:params) { { status: 'open', assignee_type: 'me', page: 1 } }

      it 'returns paginated conversations' do
        create_list(:conversation, 50, account: account, inbox: inbox, assignee: user_1)
        result = conversation_finder.perform
        expect(result[:conversations].length).to be 25
      end
    end

    context 'with perform_meta_only' do
      let(:params) { { assignee_type: 'assigned' } }

      it 'returns only count without conversations' do
        result = conversation_finder.perform_meta_only
        expect(result).to have_key(:count)
        expect(result).not_to have_key(:conversations)
      end

      it 'returns the correct counts' do
        result = conversation_finder.perform_meta_only
        expect(result[:count]).to eq({
                                       mine_count: 2,
                                       assigned_count: 3,
                                       unassigned_count: 1,
                                       all_count: 4
                                     })
      end

      it 'returns same counts as perform' do
        meta_result = conversation_finder.perform_meta_only
        full_result = conversation_finder.perform
        expect(meta_result[:count]).to eq(full_result[:count])
      end
    end

    context 'with unattended' do
      let(:params) { { status: 'open', assignee_type: 'me', conversation_type: 'unattended' } }

      it 'returns unattended conversations' do
        create(:conversation, account: account, first_reply_created_at: Time.now.utc, assignee: user_1) # attended_conversation
        create(:conversation, account: account, first_reply_created_at: nil, assignee: user_1) # unattended_conversation_no_first_reply
        create(:conversation, account: account, first_reply_created_at: Time.now.utc,
                              assignee: user_1, waiting_since: Time.now.utc) # unattended_conversation_waiting_since

        result = conversation_finder.perform
        expect(result[:conversations].length).to be 2
      end
    end
  end
end
