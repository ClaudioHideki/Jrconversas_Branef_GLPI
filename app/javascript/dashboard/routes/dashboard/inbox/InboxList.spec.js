import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { defineComponent, reactive, ref } from 'vue';
import { createStore } from 'vuex';
import { createPinia } from 'pinia';
import { enableAutoUnmount, flushPromises, mount } from '@vue/test-utils';
import { INBOX_TYPES } from 'dashboard/helper/inbox';
import JrcContactCenterAPI from 'dashboard/api/jrcContactCenter';
import ConversationAPI from 'dashboard/api/conversations';
import InboxList from './InboxList.vue';
import conversationGetters from 'dashboard/store/modules/conversations/getters';
import { mutations as conversationMutations } from 'dashboard/store/modules/conversations';
import mutationTypes from 'dashboard/store/mutation-types';
import { routes as webphoneRoutes } from '../webphone/routes';
import { openEmbeddedSoftphone } from '../webphone/useEmbeddedSoftphone';

const mocks = vi.hoisted(() => ({ route: null, router: null, sip: null }));
vi.mock('dashboard/routes/dashboard/webphone/useSipWebphone', () => ({
  useSipWebphone: () => mocks.sip,
}));
vi.mock('vue-router', async importOriginal => ({
  ...(await importOriginal()),
  useRoute: () => mocks.route,
  useRouter: () => mocks.router,
}));
vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, params) =>
      key === 'JRC_CONTACT_CENTER.INBOX_360.LABEL_COUNT' && params
        ? `${params.label} (${params.count})`
        : key,
  }),
}));
vi.mock('dashboard/api/jrcContactCenter', () => ({
  default: { calls: vi.fn(), context: vi.fn(), agentState: vi.fn() },
}));
vi.mock('dashboard/api/conversations', () => ({
  default: {
    sharedContext: vi.fn().mockResolvedValue({
      data: { meta: { shared_scope: { enabled: false, inbox_ids: [] } } },
    }),
  },
}));
enableAutoUnmount(afterEach);

const ConversationPanel = defineComponent({
  setup: () => ({ account: mocks.route.params.accountId }),
  template: '<div data-testid="conversation-panel">{{ account }}</div>',
});
const call = {
  id: 7,
  ani: '+550000000001',
  direction: 'inbound',
  status: 'connected',
};
let store;

const mountInbox = () =>
  mount(InboxList, {
    global: {
      plugins: [store, createPinia()],
      stubs: {
        Dialog: { methods: { open() {}, close() {} }, template: '<div />' },
        RouterLink: {
          name: 'RouterLink',
          props: ['to'],
          template: '<a><slot /></a>',
        },
        RouterView: ConversationPanel,
        Spinner: { template: '<div data-testid="loading" />' },
        ConversationCard: {
          props: ['chat', 'statusLabel'],
          template:
            '<section><div data-testid="conversation">{{ chat.id }}</div><span data-testid="conversation-status">{{ statusLabel }}</span></section>',
        },
        CallWorkspace: {
          props: ['accountId', 'callId', 'context'],
          template:
            '<div data-testid="call-workspace">{{ accountId }}:{{ callId }}</div>',
        },
      },
    },
  });

describe('omnichannel inbox', () => {
  it('restores a hidden selection only after the server returns its authorized row', async () => {
    const account = store.state.currentUser.accounts[0];
    account.role = 'administrator';
    account.permissions = ['administrator'];
    ConversationAPI.sharedContext.mockResolvedValue({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    const row = { id: 33, inbox_id: 11, status: 'resolved', meta: {} };
    store.state.workspacePages = [[row]];
    store.state.workspaceTotal = 1;
    mocks.route.params = { accountId: '1', type: 'conversation', id: 33 };
    const wrapper = mountInbox();
    await flushPromises();
    const filter = () =>
      wrapper.get(
        'select[aria-label="JRC_CONTACT_CENTER.INBOX_360.HANDLING.FILTER"]'
      );
    store.state.workspacePages = [[]];
    store.state.workspaceTotal = 0;
    await filter().setValue('human');
    await flushPromises();
    expect(mocks.route.params.id).toBeUndefined();
    store.state.workspacePages = [[row]];
    store.state.workspaceTotal = 1;
    await filter().setValue('all');
    await flushPromises();
    expect(mocks.route.params.id).toBe(33);
  });

  it('keeps 31 shared Branef rows during refresh and respects a revoked inbox', async () => {
    const scope = { enabled: true, inbox_ids: [11], bot_inbox_ids: [11] };
    store.state.sharedScopeResult = scope;
    ConversationAPI.sharedContext.mockResolvedValue({
      data: {
        meta: {
          branef_workspace: true,
          branef_handling_filter: true,
          shared_scope: scope,
        },
      },
    });
    const rows = Array.from({ length: 31 }, (_, index) => ({
      id: index + 1,
      inbox_id: 11,
      status: 'resolved',
      meta: { assignee: { id: 99 }, assignee_type: 'User' },
    }));
    store.state.workspaceTotal = 31;
    store.state.workspacePages = [rows.slice(0, 25), rows.slice(25)];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters).toMatchObject({
      assigneeType: 'mine_or_shared',
      status: 'all',
    });
    await wrapper
      .findAll('button')
      .find(btn => btn.text() === 'JRC_CONTACT_CENTER.INBOX.LOAD_MORE')
      .trigger('click');
    await flushPromises();
    expect(wrapper.get('h1').text()).toContain('31/31');
    store.commit(mutationTypes.INVALIDATE_CONVERSATION_ACCESS);
    await store.dispatch('emptyAllConversations');
    await flushPromises();
    expect(wrapper.get('h1').text()).toContain('31/31');
    let done;
    ConversationAPI.sharedContext.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          done = resolve;
        })
    );
    document.dispatchEvent(new Event('visibilitychange'));
    await flushPromises();
    expect(wrapper.get('h1').text()).toContain('31/31');
    done({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [] } } },
    });
    await flushPromises();
    expect(wrapper.findAll('[data-testid="conversation"]')).toHaveLength(0);
  });

  it('restores only the authorized Branef history after the live connection resets access', async () => {
    const account = store.state.currentUser.accounts[0];
    account.role = 'administrator';
    account.permissions = ['administrator'];
    ConversationAPI.sharedContext.mockResolvedValue({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    mocks.route.query = { assignee: 'all', status: 'all', channel: 'whatsapp' };
    const rows = Array.from({ length: 26 }, (_, index) => ({
      id: index + 1,
      inbox_id: 11,
      status: 'resolved',
      meta: { assignee: { id: 5 } },
    }));
    store.state.workspaceTotal = 26;
    store.state.workspacePages = [rows.slice(0, 25), rows.slice(25)];
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.get('h1').text()).toContain('25/26');

    let resume;
    ConversationAPI.sharedContext.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          resume = resolve;
        })
    );

    const remaining = rows.slice(1);
    store.state.workspaceTotal = remaining.length;
    store.state.workspacePages = [remaining];
    store.commit(mutationTypes.INVALIDATE_CONVERSATION_ACCESS);
    await store.dispatch('emptyAllConversations');
    await flushPromises();
    expect(wrapper.get('h1').text()).toContain('CHAT_LIST.LOADING');
    expect(wrapper.findAll('[data-testid="conversation"]')).toHaveLength(0);
    resume({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    await flushPromises();

    expect(wrapper.get('h1').text()).toContain('25/25');
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).not.toContain('1');
    expect(store.state.filters).toMatchObject({
      assigneeType: 'all',
      status: 'all',
      workspaceInboxIds: [11],
    });
  });

  it.each([
    ['administrator', 26, 'all'],
    ['agent', 2, 'me'],
  ])(
    'counts and paginates the authorized Branef list for %s',
    async (role, total, assignee) => {
      const account = store.state.currentUser.accounts[0];
      account.role = role;
      account.permissions = [role];
      ConversationAPI.sharedContext.mockResolvedValueOnce({
        data: { meta: { branef_workspace: true } },
      });
      mocks.route.query = { assignee: 'all', status: 'all' };
      store.state.workspaceTotal = total;
      const rows = Array.from({ length: total }, (_, index) => ({
        id: index + 1,
        inbox_id: 11,
        status: 'resolved',
        meta: { assignee: { id: 5 } },
      }));
      store.state.workspacePages = [rows.slice(0, 25), rows.slice(25)];
      const wrapper = mountInbox();
      await flushPromises();
      expect(store.state.filters).toMatchObject({
        assigneeType: assignee,
        branefWorkspace: true,
        page: 1,
      });
      expect(wrapper.get('h1').text()).toContain(
        `${Math.min(25, total)}/${total}`
      );
      const loadMore = () =>
        wrapper
          .findAll('button')
          .find(
            button => button.text() === 'JRC_CONTACT_CENTER.INBOX.LOAD_MORE'
          );
      if (total > 25) {
        await loadMore().trigger('click');
        await flushPromises();
        expect(wrapper.get('h1').text()).toContain('26/26');
        expect(wrapper.findAll('[data-testid="conversation"]')).toHaveLength(
          26
        );
      }
      expect(loadMore()).toBeUndefined();
    }
  );

  it('reconciles the Branef list when a conversation moves between pages', async () => {
    store.state.currentUser.accounts[0].role = 'administrator';
    store.state.currentUser.accounts[0].permissions = ['administrator'];
    ConversationAPI.sharedContext.mockResolvedValue({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    mocks.route.query = { assignee: 'all', status: 'all', handling: 'human' };
    const rows = Array.from({ length: 26 }, (_, index) => ({
      id: index + 1,
      inbox_id: 11,
      status: 'open',
      branef_resolution_enabled: true,
      meta: { assignee: { id: 5 } },
    }));
    store.state.workspaceTotal = 26;
    store.state.workspacePages = [rows.slice(0, 25), rows.slice(25)];
    const wrapper = mountInbox();
    await flushPromises();
    store.state.workspacePages = [[rows[25], ...rows.slice(0, 24)], [rows[24]]];
    await wrapper
      .findAll('button')
      .find(button => button.text() === 'JRC_CONTACT_CENTER.INBOX.LOAD_MORE')
      .trigger('click');
    await flushPromises();
    expect(wrapper.get('h1').text()).toContain('26/26');
    expect(wrapper.findAll('[data-testid="conversation"]')).toHaveLength(26);
    expect(store.state.filters).toMatchObject({
      handling: 'human',
      assigneeType: 'all',
      status: 'all',
    });
  });

  it('opens a queue in one step without carrying conflicting filters', async () => {
    store.state.currentUser.accounts[0].role = 'administrator';
    store.state.currentUser.accounts[0].permissions = ['administrator'];
    ConversationAPI.sharedContext.mockResolvedValue({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    mocks.route.query = { assignee: 'me', status: 'pending' };
    const wrapper = mountInbox();
    await flushPromises();
    await wrapper.get('[data-queue="needs_reply"]').trigger('click');
    await flushPromises();
    expect(store.state.filters).toMatchObject({
      assigneeType: 'all',
      status: 'all',
      handling: 'needs_reply',
    });
  });

  it('keeps responsibility, channel and status when switching Bot and Human', async () => {
    store.state.currentUser.accounts[0].role = 'administrator';
    store.state.currentUser.accounts[0].permissions = ['administrator'];
    ConversationAPI.sharedContext.mockResolvedValue({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    mocks.route.query = {
      assignee: 'me',
      status: 'pending',
      channel: 'whatsapp',
    };
    const wrapper = mountInbox();
    await flushPromises();
    const selector = wrapper.get(
      'select[aria-label="JRC_CONTACT_CENTER.INBOX_360.HANDLING.FILTER"]'
    );
    await selector.setValue('bot');
    await flushPromises();
    await selector.setValue('human');
    await flushPromises();
    expect(mocks.route.query).toEqual({
      assignee: 'me',
      status: 'pending',
      channel: 'whatsapp',
      handling: 'human',
    });
    expect(store.state.filters).toMatchObject({
      assigneeType: 'me',
      status: 'pending',
      workspaceInboxIds: [11],
      page: 1,
    });
    await selector.setValue('waiting');
    await flushPromises();
    expect(store.state.filters.handling).toBe('waiting');
    await selector.setValue('all');
    await flushPromises();
    expect(store.state.filters.handling).toBeUndefined();
    expect(store.state.filters.workspaceInboxIds).toEqual([11]);
    await selector.setValue('human');
    await flushPromises();
    const chooseOpen = async (key, assignee) => {
      await wrapper
        .findAll('button')
        .find(button => button.text().endsWith(key))
        .trigger('click');
      await flushPromises();
      expect(mocks.route.query).toMatchObject({
        assignee,
        status: 'open',
        channel: 'whatsapp',
      });
      expect(mocks.route.query.handling).toBeUndefined();
      expect(store.state.filters.handling).toBeUndefined();
    };
    await chooseOpen('MY_OPEN', 'me');
    await chooseOpen('ALL_OPEN', 'all');
  });
  it('excludes participation alone from my assigned Branef conversations', async () => {
    ConversationAPI.sharedContext.mockResolvedValue({
      data: { meta: { branef_workspace: true, branef_handling_filter: true } },
    });
    mocks.route.query = { assignee: 'me', status: 'open' };
    store.state.conversationPayload = [
      { id: 1, inbox_id: 11, status: 'open', meta: { assignee: { id: 5 } } },
      { id: 2, inbox_id: 11, status: 'open', meta: { participant_ids: [5] } },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.includeParticipating).toBe(false);
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['1']);
  });

  it('loads authorized pending conversations from a status deep link', async () => {
    mocks.route.query.status = 'pending';
    store.state.conversationPayload = [
      {
        id: 101,
        inbox_id: 11,
        status: 'pending',
        meta: { assignee: { id: 5 } },
      },
      { id: 102, inbox_id: 11, status: 'open', meta: { assignee: { id: 5 } } },
      {
        id: 103,
        inbox_id: 11,
        status: 'resolved',
        meta: { assignee: { id: 5 } },
      },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.status).toBe('pending');
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['101']);
    expect(
      wrapper.get('[data-testid="conversation-status-filter"]').element.value
    ).toBe('pending');
  });

  it('includes resolved history for all statuses and labels the loaded count without calling it active work', async () => {
    mocks.route.query.status = 'all';
    store.state.conversationPayload = [
      {
        id: 101,
        inbox_id: 11,
        status: 'pending',
        meta: { assignee: { id: 5 } },
      },
      { id: 102, inbox_id: 11, status: 'open', meta: { assignee: { id: 5 } } },
      {
        id: 103,
        inbox_id: 11,
        status: 'resolved',
        meta: { assignee: { id: 5 } },
      },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.status).toBe('all');
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['101', '102', '103']);
    expect(wrapper.get('[data-testid="inbox-list"] h1').text()).toContain(
      'STATUS_TITLES.ALL (3)'
    );
    expect(wrapper.get('[data-testid="inbox-list"] h1').text()).not.toContain(
      'ACTIVE_INTERACTIONS'
    );
  });

  it.each([undefined, 'invalid', ['all', 'pending']].map(value => [value]))(
    'preserves open as the default for an absent or invalid status %j',
    async status => {
      mocks.route.query.status = status;
      const wrapper = mountInbox();
      await flushPromises();
      expect(store.state.filters.status).toBe('open');
      expect(
        wrapper.get('[data-testid="conversation-status-filter"]').element.value
      ).toBe('open');
    }
  );

  it('updates status in the URL and restores the default through browser navigation', async () => {
    const wrapper = mountInbox();
    await flushPromises();
    await wrapper
      .get('[data-testid="conversation-status-filter"]')
      .setValue('pending');
    await flushPromises();
    expect(mocks.route.query.status).toBe('pending');
    expect(store.state.filters.status).toBe('pending');
    mocks.route.query.status = 'all';
    await flushPromises();
    expect(store.state.filters.status).toBe('all');
    delete mocks.route.query.status;
    await flushPromises();
    expect(store.state.filters.status).toBe('open');
  });

  it('invalidates the old status and exhausted page before awaiting fresh sharing metadata', async () => {
    const wrapper = mountInbox();
    await flushPromises();
    store.state.ended = true;
    let resolveScope;
    ConversationAPI.sharedContext.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          resolveScope = resolve;
        })
    );
    mocks.route.query.status = 'pending';
    await flushPromises();
    expect(store.state.filters.status).toBe('pending');
    expect(store.state.ended).toBe(false);
    resolveScope({
      data: { meta: { shared_scope: { enabled: false, inbox_ids: [] } } },
    });
    await flushPromises();
    expect(
      wrapper.get('[data-testid="conversation-status-filter"]').element.value
    ).toBe('pending');
  });

  it.each([0, 1, 26])(
    'updates the BRANEF Bot counter on live arrivals and handoff, starting at %i',
    async total => {
      store.state.currentUser.accounts[0].role = 'administrator';
      store.state.currentUser.accounts[0].permissions = ['administrator'];
      ConversationAPI.sharedContext.mockResolvedValue({
        data: {
          meta: { branef_workspace: true, branef_handling_filter: true },
        },
      });
      mocks.route.query = { assignee: 'all', status: 'all', handling: 'bot' };
      const bot = id => ({
        id,
        inbox_id: 11,
        status: 'pending',
        branef_resolution_enabled: true,
        meta: {},
      });
      const rows = Array.from({ length: total }, (_, index) => bot(index + 1));
      store.state.workspaceTotal = total;
      store.state.workspacePages = [rows.slice(0, 25), rows.slice(25)];
      const wrapper = mountInbox();
      await flushPromises();
      const loaded = Math.min(25, total);
      const count = () => wrapper.get('h1').text();
      expect(count()).toContain(`${loaded}/${total}`);
      store.state.conversations.push(bot(101));
      await flushPromises();
      expect(count()).toContain(`${loaded + 1}/${total + 1}`);
      store.state.conversations.at(-1).meta = { assignee: { id: 5 } };
      await flushPromises();
      expect(count()).toContain(`${loaded}/${total}`);
      if (loaded) {
        store.state.conversations[0].status = 'resolved';
        await flushPromises();
        expect(count()).toContain(`${loaded - 1}/${total - 1}`);
      }
    }
  );

  it('keeps realtime rows within the selected pending status', async () => {
    mocks.route.query.status = 'pending';
    store.state.conversationPayload = [
      {
        id: 101,
        inbox_id: 11,
        status: 'pending',
        meta: { assignee: { id: 5 } },
      },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['101']);
    store.state.conversations.push({
      id: 102,
      inbox_id: 11,
      status: 'open',
      meta: { assignee: { id: 5 } },
    });
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['101']);
    store.state.conversations[0].status = 'resolved';
    await flushPromises();
    expect(wrapper.findAll('[data-testid="conversation"]')).toHaveLength(0);
  });

  it('does not broaden assignment permissions when requesting all statuses', async () => {
    mocks.route.query.status = 'all';
    mocks.route.query.assignee = 'all';
    store.state.conversationPayload = [
      {
        id: 101,
        inbox_id: 11,
        status: 'resolved',
        meta: { assignee: { id: 5 } },
      },
      {
        id: 102,
        inbox_id: 11,
        status: 'resolved',
        meta: { assignee: { id: 99 } },
      },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.assigneeType).toBe('me');
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['101']);
  });
  it('defaults an authorized ordinary member to own and shared conversations without changing their assignments', async () => {
    ConversationAPI.sharedContext.mockResolvedValueOnce({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [11] } } },
    });
    store.state.sharedScopeResult = { enabled: true, inbox_ids: [11] };
    store.state.conversationPayload = [
      {
        id: 1,
        inbox_id: 11,
        meta: { assignee: { id: 99 }, assignee_type: 'User' },
      },
      {
        id: 2,
        inbox_id: 12,
        meta: { assignee: { id: 99 }, assignee_type: 'User' },
      },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.assigneeType).toBe('mine_or_shared');
    expect(wrapper.text()).toContain(
      'JRC_CONTACT_CENTER.INBOX.ASSIGNEE.MINE_OR_SHARED'
    );
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['1']);
  });

  it('drops a previous sharing proof when the list request cannot return a fresh scope', async () => {
    ConversationAPI.sharedContext.mockResolvedValueOnce({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [11] } } },
    });
    const dispatch = store.dispatch;
    vi.spyOn(store, 'dispatch').mockImplementation((type, ...args) =>
      type === 'fetchAllConversations'
        ? Promise.resolve(null)
        : dispatch(type, ...args)
    );
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.assigneeType).toBe('me');
    expect(wrapper.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX.ASSIGNEE.MINE_OR_SHARED'
    );
  });

  it('revalidates sharing before showing an incoming realtime conversation from a previous sharing proof', async () => {
    ConversationAPI.sharedContext.mockResolvedValueOnce({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [11] } } },
    });
    store.state.sharedScopeResult = { enabled: true, inbox_ids: [11] };
    const wrapper = mountInbox();
    await flushPromises();
    let resolveScope;
    ConversationAPI.sharedContext.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          resolveScope = resolve;
        })
    );
    store.state.conversations.push({
      id: 999,
      status: 'open',
      inbox_id: 11,
      meta: { assignee: { id: 99 }, assignee_type: 'User' },
    });
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).not.toContain('999');
    expect(resolveScope).toBeTypeOf('function');
    resolveScope({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [] } } },
    });
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).not.toContain('999');
  });

  it('refreshes the routing proof while visible even when a remote automation change sends no local event', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    try {
      ConversationAPI.sharedContext.mockResolvedValueOnce({
        data: { meta: { shared_scope: { enabled: true, inbox_ids: [11] } } },
      });
      store.state.sharedScopeResult = { enabled: true, inbox_ids: [11] };
      store.state.conversationPayload = [
        {
          id: 999,
          inbox_id: 11,
          meta: { assignee: { id: 99 }, assignee_type: 'User' },
        },
      ];
      const wrapper = mountInbox();
      await flushPromises();
      expect(
        wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
      ).toContain('999');
      ConversationAPI.sharedContext.mockResolvedValueOnce({
        data: { meta: { shared_scope: { enabled: true, inbox_ids: [] } } },
      });
      await vi.advanceTimersByTimeAsync(15000);
      await flushPromises();
      expect(
        wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
      ).not.toContain('999');
      wrapper.unmount();
    } finally {
      vi.useRealTimers();
    }
  });

  it('excludes a removed inbox immediately even if an in-flight scope response still lists it', async () => {
    ConversationAPI.sharedContext.mockResolvedValueOnce({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [11] } } },
    });
    store.state.sharedScopeResult = { enabled: true, inbox_ids: [11] };
    store.state.conversationPayload = [
      {
        id: 999,
        inbox_id: 11,
        meta: { assignee: { id: 99 }, assignee_type: 'User' },
      },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    let resolveScope;
    ConversationAPI.sharedContext.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          resolveScope = resolve;
        })
    );
    store.state.inboxes = store.state.inboxes.filter(inbox => inbox.id !== 11);
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).not.toContain('999');
    resolveScope({
      data: { meta: { shared_scope: { enabled: true, inbox_ids: [11] } } },
    });
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).not.toContain('999');
  });
  it('keeps Voice and the central dialer for an authorized SIP extension when Contact Center is off', async () => {
    store.state.feature = false;
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.find('[data-channel="voice"]').exists()).toBe(true);
    expect(
      wrapper.findAll('[data-channel]')[0].attributes('data-channel')
    ).toBe('voice');
    expect(openEmbeddedSoftphone(1, '1411')).toBe(true);
    await flushPromises();
    expect(wrapper.get('[data-central-voice]').isVisible()).toBe(true);
    expect(wrapper.get('[data-central-dialer] input').element.value).toBe(
      '1411'
    );
    expect(mocks.sip.call).not.toHaveBeenCalled();
    expect(JrcContactCenterAPI.calls).not.toHaveBeenCalled();
    expect(JrcContactCenterAPI.context).not.toHaveBeenCalled();
    expect(JrcContactCenterAPI.agentState).not.toHaveBeenCalled();
  });
  it('does not expose SIP presentation to an Account member without the existing webphone permission', async () => {
    store.state.feature = false;
    store.state.currentUser.accounts[0].permissions = ['contact_manage'];
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.find('[data-channel="voice"]').exists()).toBe(false);
    expect(openEmbeddedSoftphone(1)).toBe(false);
    expect(wrapper.find('[data-inbox-softphone]').exists()).toBe(false);
    expect(JrcContactCenterAPI.context).not.toHaveBeenCalled();
  });
  it('uses the HOYA workspace without enabling Call Center or requesting voice data', async () => {
    store.state.feature = false;
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.find('[data-testid="hoya-inbox-workspace"]').exists()).toBe(
      true
    );
    expect(wrapper.find('[data-testid="customer-column"]').exists()).toBe(true);
    expect(JrcContactCenterAPI.calls).not.toHaveBeenCalled();
    expect(JrcContactCenterAPI.context).not.toHaveBeenCalled();
    expect(JrcContactCenterAPI.agentState).not.toHaveBeenCalled();
  });
  beforeEach(() => {
    ConversationAPI.sharedContext.mockReset().mockResolvedValue({
      data: { meta: { shared_scope: { enabled: false, inbox_ids: [] } } },
    });
    mocks.sip = Object.fromEntries(
      Object.entries({
        accountId: 1,
        callId: '',
        incoming: false,
        hasCall: false,
        established: false,
        held: false,
        muted: false,
        holdPending: false,
        transferring: false,
        errorMessage: '',
        credential: { extension: '1410' },
        remoteNumber: '',
        duration: '',
        destination: '',
        sessionState: '',
        configured: true,
        registered: true,
        extensionEnabled: true,
        connecting: false,
      }).map(([key, value]) => [key, ref(value)])
    );
    [
      'call',
      'answer',
      'reject',
      'hangup',
      'setMuted',
      'setHold',
      'pressKey',
    ].forEach(key => {
      mocks.sip[key] = vi.fn();
    });
    mocks.route = reactive({ params: { accountId: '1' }, query: {} });
    mocks.router = {
      replace: vi.fn(async target => {
        mocks.route.query = target.query;
        mocks.route.params = target.params;
      }),
      push: vi.fn(),
      resolve: vi.fn(target =>
        webphoneRoutes.find(row => row.name === target.name)
      ),
    };
    store = createStore({
      state: () => ({
        currentUser: {
          id: 5,
          accounts: [
            {
              id: 1,
              role: 'agent',
              custom_role_id: null,
              permissions: ['agent'],
            },
            {
              id: 2,
              role: 'agent',
              custom_role_id: null,
              permissions: ['agent'],
            },
          ],
        },
        feature: true,
        inboxes: [
          { id: 11, channel_type: INBOX_TYPES.WHATSAPP },
          { id: 12, channel_type: INBOX_TYPES.EMAIL },
          { id: 13, channel_type: INBOX_TYPES.INSTAGRAM },
        ],
        conversations: [],
        conversationError: false,
        ended: false,
        conversationPayload: [],
        filters: {},
      }),
      getters: {
        'conversationPage/getHasEndReached': state => () => state.ended,
        getSelectedChat: () => ({}),
        getCurrentUser: state => state.currentUser,
        getCurrentAccountId: () => Number(mocks.route.params.accountId),
        getCurrentRole: state =>
          state.currentUser.accounts.find(
            a => a.id === Number(mocks.route.params.accountId)
          ).role,
        getCurrentCustomRoleId: state =>
          state.currentUser.accounts.find(
            a => a.id === Number(mocks.route.params.accountId)
          ).custom_role_id,
        'inboxes/getAllInboxes': state => state.inboxes,
        'inboxes/getInboxById': state => id =>
          state.inboxes.find(inbox => inbox.id === id),
        'accounts/isFeatureEnabledonAccount': state => () => state.feature,
        getAllStatusChats: (state, getters, rootState, rootGetters) =>
          conversationGetters.getAllStatusChats(
            { allConversations: state.conversations },
            getters,
            rootState,
            rootGetters
          ),
        getChatListLoadingStatus: () => false,
        getConversationListAccessVersion: state =>
          state.conversationListAccessVersion || 0,
        getChatListErrorStatus: state => state.conversationError,
      },
      mutations: {
        [mutationTypes.INVALIDATE_CONVERSATION_ACCESS]:
          conversationMutations[mutationTypes.INVALIDATE_CONVERSATION_ACCESS],
      },
      actions: {
        'inboxes/get': vi.fn(),
        'conversationPage/reset': ({ state }) => {
          state.ended = false;
        },
        clearSelectedState: vi.fn(),
        emptyAllConversations: ({ state }) => {
          state.conversations = [];
        },
        updateChatListFilters: ({ state }, filters) => {
          state.filters = { ...state.filters, ...filters };
        },
        fetchAllConversations: ({ state }) => {
          if (state.workspacePages) {
            const page = state.filters.page;
            const rows = state.workspacePages[page - 1] || [];
            state.conversations =
              page === 1
                ? rows
                : Array.from(
                    new Map(
                      [...state.conversations, ...rows].map(row => [
                        row.id,
                        row,
                      ])
                    ).values()
                  );
            return {
              meta: {
                shared_scope: state.sharedScopeResult,
                workspace_total: state.workspaceTotal,
                workspace_has_more: Boolean(state.workspacePages[page]?.length),
              },
            };
          }
          state.conversationError = false;
          state.conversations = state.conversationPayload.map(conversation => ({
            status: 'open',
            ...conversation,
          }));
          return { meta: { shared_scope: state.sharedScopeResult } };
        },
      },
    });
    JrcContactCenterAPI.calls.mockResolvedValue({ data: { items: [call] } });
    JrcContactCenterAPI.agentState.mockResolvedValue({
      data: { item: { state: 'available' } },
    });
    JrcContactCenterAPI.context.mockResolvedValue({
      data: { capabilities: { operate: true } },
    });
  });

  it.each([false, true])(
    'requires an explicit retry after a conversation error with Contact Center enabled=%s',
    async feature => {
      store.state.feature = feature;
      const dispatch = vi.spyOn(store, 'dispatch');
      const wrapper = mountInbox();
      await flushPromises();
      dispatch.mockClear();
      store.state.conversationError = true;
      await flushPromises();
      expect(wrapper.get('[role="alert"]').text()).toContain(
        'CHAT_LIST.LOAD_ERROR'
      );
      expect(wrapper.text()).not.toContain('Carregar mais atendimentos');
      expect(dispatch).not.toHaveBeenCalledWith('fetchAllConversations');
      const retry = wrapper
        .findAll('button')
        .find(button => button.text() === 'CHAT_LIST.RETRY');
      expect(retry).toBeDefined();
      await retry.trigger('click');
      await flushPromises();
      expect(dispatch).toHaveBeenCalledWith('fetchAllConversations');
      expect(store.state.filters).toEqual(
        expect.objectContaining({ page: 1, assigneeType: 'me' })
      );
      expect(store.state.conversationError).toBe(false);
      expect(wrapper.find('[role="alert"]').exists()).toBe(false);
    }
  );

  it('defaults ordinary agents to mine and rejects an all-assignees URL', async () => {
    mocks.route.query.assignee = 'all';
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters.assigneeType).toBe('me');
    expect(wrapper.text()).toContain('JRC_CONTACT_CENTER.INBOX.ASSIGNEE.ME');
    expect(wrapper.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX.ASSIGNEE.ALL'
    );
    expect(wrapper.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX.ASSIGNEE.UNASSIGNED'
    );
    expect(JrcContactCenterAPI.calls).toHaveBeenLastCalledWith(
      1,
      expect.objectContaining({ assignee_type: 'me' })
    );
  });

  it('does not elevate a participating-only custom role', async () => {
    store.state.currentUser.accounts[0].custom_role_id = 4;
    store.state.currentUser.accounts[0].permissions = [
      'jrc_contact_center_view',
      'conversation_participating_manage',
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX.ASSIGNEE.ALL'
    );
  });

  it('refetches authorized filters when the URL changes and when navigating back', async () => {
    store.state.currentUser.accounts[0].role = 'administrator';
    store.state.currentUser.accounts[0].permissions = ['administrator'];
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.text()).toContain(
      'JRC_CONTACT_CENTER.INBOX.ASSIGNEE.UNASSIGNED'
    );
    mocks.route.query.assignee = 'all';
    await flushPromises();
    expect(store.state.filters.assigneeType).toBe('all');
    expect(JrcContactCenterAPI.calls).toHaveBeenLastCalledWith(
      1,
      expect.objectContaining({ assignee_type: 'all' })
    );
    mocks.route.query.assignee = 'me';
    await flushPromises();
    expect(JrcContactCenterAPI.calls).toHaveBeenLastCalledWith(
      1,
      expect.objectContaining({ assignee_type: 'me' })
    );
  });

  it('lists all requested states without taking control, then switches to the open filter', async () => {
    mocks.route.query.status = 'all';
    store.state.currentUser.accounts[0].role = 'administrator';
    store.state.currentUser.accounts[0].permissions = ['administrator'];
    mocks.route.query.assignee = 'all';
    store.state.conversationPayload = [
      { id: 301, inbox_id: 11, status: 'open', meta: {} },
      { id: 302, inbox_id: 11, status: 'pending', meta: {} },
      { id: 303, inbox_id: 11, status: 'resolved', meta: {} },
      { id: 304, inbox_id: 11, status: 'snoozed', meta: {} },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(store.state.filters).toMatchObject({
      status: 'all',
      assigneeType: 'all',
      page: 1,
    });
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['301', '302', '303', '304']);
    expect(
      wrapper
        .findAll('[data-testid="conversation-status"]')
        .map(row => row.text())
    ).toEqual([
      'JRC_CONTACT_CENTER.INBOX_360.CONVERSATION_STATES.open',
      'JRC_CONTACT_CENTER.INBOX_360.CONVERSATION_STATES.pending',
      'JRC_CONTACT_CENTER.INBOX_360.CONVERSATION_STATES.resolved',
      'JRC_CONTACT_CENTER.INBOX_360.CONVERSATION_STATES.snoozed',
    ]);
    const dispatch = vi.spyOn(store, 'dispatch');
    dispatch.mockClear();
    await wrapper.findAll('[data-testid="conversation"]')[1].trigger('click');
    expect(mocks.router.push).toHaveBeenCalledWith({
      name: 'inbox_view_conversation',
      params: { accountId: '1', type: 'conversation', id: 302 },
      query: mocks.route.query,
    });
    expect(dispatch).not.toHaveBeenCalled();
    expect(store.state.conversations[1].status).toBe('pending');
    store.state.conversationPayload[1].status = 'open';
    mocks.route.query.status = 'open';
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['301', '302']);
    store.state.conversations[1].status = 'resolved';
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['301']);
  });

  it.each([
    ['me', ['403'], [], ['401']],
    ['unassigned', ['401', '404'], ['401', '404'], ['404']],
    [
      'all',
      ['401', '402', '403', '404'],
      ['401', '402', '403', '404'],
      ['401', '402', '403', '404'],
    ],
  ])(
    'keeps %s scoped when websocket updates insert and reassign pending conversations',
    async (assignee, initial, afterPeerAssignment, afterMyAssignment) => {
      mocks.route.query.status = 'pending';
      store.state.currentUser.accounts[0].role = 'administrator';
      store.state.currentUser.accounts[0].permissions = ['administrator'];
      mocks.route.query.assignee = assignee;
      const wrapper = mountInbox();
      await flushPromises();
      const websocketState = { allConversations: store.state.conversations };
      [
        { id: 401, inbox_id: 11, status: 'pending', meta: { assignee: null } },
        {
          id: 402,
          inbox_id: 11,
          status: 'pending',
          meta: { assignee: { id: 2 } },
        },
        {
          id: 403,
          inbox_id: 11,
          status: 'pending',
          meta: { assignee: { id: 5 } },
        },
        {
          id: 404,
          inbox_id: 11,
          status: 'pending',
          meta: { assignee: { id: 5 }, assignee_type: 'AgentBot' },
        },
      ].forEach(conversation => {
        conversationMutations[mutationTypes.UPDATE_CONVERSATION](
          websocketState,
          conversation
        );
      });
      await flushPromises();
      expect(
        wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
      ).toEqual(initial);
      conversationMutations[mutationTypes.UPDATE_CONVERSATION](websocketState, {
        id: 403,
        meta: { assignee: { id: 2 } },
      });
      await flushPromises();
      expect(
        wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
      ).toEqual(afterPeerAssignment);
      conversationMutations[mutationTypes.UPDATE_CONVERSATION](websocketState, {
        id: 401,
        meta: { assignee: { id: 5 } },
      });
      await flushPromises();
      expect(
        wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
      ).toEqual(afterMyAssignment);
    }
  );

  it('offers configured messaging and social channels alongside voice', async () => {
    store.state.conversationPayload = [
      { id: 101, inbox_id: 11, meta: { assignee: { id: 5 } } },
      { id: 102, inbox_id: 12, meta: { assignee: { id: 5 } } },
      { id: 103, inbox_id: 13, meta: { assignee: { id: 5 } } },
      { id: 104, inbox_id: 11, meta: { assignee: { id: 9 } } },
      { id: 105, inbox_id: 11, meta: {} },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.text()).toContain('JRC_CONTACT_CENTER.INBOX.CHANNELS.VOICE');
    expect(wrapper.text()).toContain('WhatsApp');
    expect(wrapper.text()).toContain('E-mail');
    expect(wrapper.text()).toContain(
      'JRC_CONTACT_CENTER.INBOX.CHANNELS.SOCIAL'
    );
    expect(wrapper.text()).toContain(call.ani);
    await wrapper
      .get('select[aria-label="JRC_CONTACT_CENTER.INBOX.CHANNEL_FILTER_LABEL"]')
      .setValue('whatsapp');
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['101']);
    expect(wrapper.text()).not.toContain(call.ani);
    await wrapper
      .get('select[aria-label="JRC_CONTACT_CENTER.INBOX.CHANNEL_FILTER_LABEL"]')
      .setValue('social');
    await flushPromises();
    expect(
      wrapper.findAll('[data-testid="conversation"]').map(row => row.text())
    ).toEqual(['103']);
  });

  it('opens voice in the existing account-scoped inbox route', async () => {
    const wrapper = mountInbox();
    await flushPromises();
    await wrapper
      .findAll('button')
      .find(b => b.text().includes(call.ani))
      .trigger('click');
    expect(mocks.router.push).toHaveBeenCalledWith(
      expect.objectContaining({
        name: 'inbox_view_conversation',
        params: { accountId: '1', type: 'call', id: 7 },
      })
    );
    mocks.route.params.type = 'call';
    mocks.route.params.id = '7';
    await flushPromises();
    expect(wrapper.get('[data-testid="call-workspace"]').text()).toBe('1:7');
    const toggle = wrapper.get(
      'button[aria-label="JRC_CONTACT_CENTER.INBOX_360.TOGGLE_LIST"]'
    );
    await toggle.trigger('click');
    expect(toggle.attributes('aria-expanded')).toBe('true');
    expect(wrapper.get('[data-testid="call-workspace"]').text()).toBe('1:7');
    expect(mocks.route.params.accountId).toBe('1');
    expect(mocks.route.query).toEqual({});
  });

  it('discards voice and conversation view state from the previous account', async () => {
    let resolveOld;
    JrcContactCenterAPI.calls.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          resolveOld = resolve;
        })
    );
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.get('[data-testid="conversation-panel"]').text()).toBe('1');
    mocks.route.params.accountId = '2';
    JrcContactCenterAPI.calls.mockResolvedValue({
      data: { items: [{ ...call, id: 8, ani: '+550000000002' }] },
    });
    await flushPromises();
    resolveOld({ data: { items: [call] } });
    await flushPromises();
    expect(wrapper.text()).toContain('+550000000002');
    expect(wrapper.text()).not.toContain(call.ani);
    expect(wrapper.get('[data-testid="conversation-panel"]').text()).toBe('2');
  });

  it('discards an old all-assignees voice response after returning to mine', async () => {
    store.state.currentUser.accounts[0].role = 'administrator';
    store.state.currentUser.accounts[0].permissions = ['administrator'];
    mocks.route.query.assignee = 'all';
    let resolveOld;
    JrcContactCenterAPI.calls.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          resolveOld = resolve;
        })
    );
    const wrapper = mountInbox();
    await flushPromises();
    mocks.route.query.assignee = 'me';
    await flushPromises();
    resolveOld({ data: { items: [{ ...call, ani: 'PEER-CALL' }] } });
    await flushPromises();
    expect(wrapper.text()).toContain(call.ani);
    expect(wrapper.text()).not.toContain('PEER-CALL');
  });

  it('keeps Contact Center records unavailable while allowing the independently authorized SIP presentation', async () => {
    store.state.feature = false;
    const wrapper = mountInbox();
    await flushPromises();
    expect(JrcContactCenterAPI.calls).not.toHaveBeenCalled();
    expect(JrcContactCenterAPI.context).not.toHaveBeenCalled();
    expect(wrapper.text()).not.toContain(call.ani);
    expect(wrapper.find('[data-channel="voice"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="call-workspace"]').exists()).toBe(false);
  });

  it('clears Contact Center records when its feature is removed without removing authorized SIP presentation', async () => {
    store.state.feature = false;
    const wrapper = mountInbox();
    await flushPromises();
    expect(JrcContactCenterAPI.calls).not.toHaveBeenCalled();

    store.state.feature = true;
    await flushPromises();
    expect(JrcContactCenterAPI.calls).toHaveBeenCalledWith(1, {
      limit: 50,
      assignee_type: 'me',
    });
    expect(wrapper.text()).toContain(call.ani);

    store.state.feature = false;
    await flushPromises();
    expect(wrapper.text()).not.toContain(call.ani);
    expect(wrapper.find('[data-channel="voice"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="call-workspace"]').exists()).toBe(false);
  });

  it('shows an error instead of an endless voice workspace spinner', async () => {
    mocks.route.params = { accountId: '1', type: 'call', id: '7' };
    mocks.route.query.channel = 'voice';
    JrcContactCenterAPI.calls.mockRejectedValueOnce(new Error('denied'));
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.find('[role="alert"]').text()).toBe(
      'JRC_CONTACT_CENTER.COMMON.ERROR'
    );
    expect(wrapper.find('[data-testid="loading"]').exists()).toBe(false);
    expect(wrapper.find('[data-testid="call-workspace"]').exists()).toBe(false);
  });

  it('preserves the contextual tabs and adds the eight scoped native tools after Tasks', async () => {
    const wrapper = mountInbox();
    await flushPromises();
    ['inbox-list', 'interaction-workspace', 'customer-column'].forEach(
      region => {
        expect(wrapper.find(`[data-testid="${region}"]`).exists()).toBe(true);
      }
    );
    const voiceGroup = wrapper.get('[data-channel="voice"] > button');
    await voiceGroup.trigger('click');
    expect(voiceGroup.attributes('aria-expanded')).toBe('false');
    expect(
      wrapper.get('[data-channel="voice"] > div').element.style.display
    ).toBe('none');
    await voiceGroup.trigger('click');
    expect(
      wrapper.get('[data-channel="voice"] > div').element.style.display
    ).toBe('');
    expect(wrapper.text()).toContain(call.ani);
    const tabs = wrapper
      .get('nav[aria-label="JRC_CONTACT_CENTER.INBOX_360.WORKSPACE_TABS"]')
      .findAll('button');
    expect(
      tabs.slice(0, 8).map(button => button.attributes('aria-label'))
    ).toEqual(
      [
        'CONVERSATION',
        'OVERVIEW',
        'SCRIPT',
        'CUSTOMER_DATA',
        'ORDERS',
        'CASES',
        'HISTORY',
        'TASKS',
      ].map(key => `JRC_CONTACT_CENTER.INBOX_360.${key}`)
    );
    expect(
      tabs.slice(8).map(button => button.attributes('data-conversation-tool'))
    ).toEqual([
      'conversation_actions',
      'macros',
      'conversation_info',
      'contact_attributes',
      'contact_notes',
      'shared_files',
      'previous_conversation',
      'conversation_participants',
    ]);
    tabs.slice(8).forEach(button => {
      expect(button.attributes('disabled')).toBeDefined();
    });
    await tabs[4].trigger('click');
    expect(tabs[4].attributes('aria-pressed')).toBe('true');
    expect(wrapper.text()).toContain(
      'JRC_CONTACT_CENTER.INBOX_360.ORDERS_EMPTY'
    );
  });

  it('waits for list bootstrap before mounting a directly linked conversation', async () => {
    mocks.route.params = { accountId: '1', type: 'conversation', id: '101' };
    let resolveList;
    const dispatch = store.dispatch.bind(store);
    vi.spyOn(store, 'dispatch').mockImplementation((type, ...args) =>
      type === 'fetchAllConversations'
        ? new Promise(resolve => {
            resolveList = resolve;
          })
        : dispatch(type, ...args)
    );
    const wrapper = mountInbox();
    await flushPromises();
    expect(wrapper.find('[data-testid="conversation-panel"]').exists()).toBe(
      false
    );
    expect(store.state.filters.assigneeType).toBe('me');
    resolveList();
    await flushPromises();
    expect(wrapper.get('[data-testid="conversation-panel"]').text()).toBe('1');
  });

  it('opens a messaging conversation without dropping the authorized account or filter', async () => {
    store.state.conversationPayload = [
      { id: 101, inbox_id: 11, meta: { assignee: { id: 5 } } },
    ];
    const wrapper = mountInbox();
    await flushPromises();
    await wrapper.get('[data-testid="conversation"]').trigger('click');
    expect(mocks.router.push).toHaveBeenCalledWith({
      name: 'inbox_view_conversation',
      params: { accountId: '1', type: 'conversation', id: 101 },
      query: mocks.route.query,
    });
  });
});
