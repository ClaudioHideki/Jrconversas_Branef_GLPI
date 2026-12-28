import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ref } from 'vue';
import { createStore } from 'vuex';
import { enableAutoUnmount, flushPromises, mount } from '@vue/test-utils';
import { useSipWebphone } from 'dashboard/routes/dashboard/webphone/useSipWebphone';
import CCAPI from 'dashboard/api/jrcContactCenter';
import ConversationApi from 'dashboard/api/inbox/conversation';
import HoyaInboxWorkspace from './HoyaInboxWorkspace.vue';
import { openEmbeddedSoftphone } from '../webphone/useEmbeddedSoftphone';
import { CONVERSATION_TOOLS } from './conversationTools';
import { GLOBAL_VOICE_SHELL } from '../webphone/voiceShell';
vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key, locale: ref('pt_BR') }),
}));
vi.mock('dashboard/stores/calls', () => ({
  useCallsStore: () => ({ hasActiveCall: false, hasIncomingCall: false }),
}));
vi.mock('dashboard/composables/useWhatsappCallSession', () => ({
  useWhatsappCallSession: () => ({ isInitiating: ref(false) }),
}));
vi.mock('vue-router', async importOriginal => ({
  ...(await importOriginal()),
  useRoute: () => ({ query: {} }),
}));
vi.mock('dashboard/routes/dashboard/webphone/useSipWebphone', () => ({
  useSipWebphone: vi.fn(),
}));
vi.mock('dashboard/api/jrcContactCenter', () => ({
  default: {
    agentState: vi.fn(),
    qualifications: vi.fn(),
    startQualification: vi.fn(),
    completeQualification: vi.fn(),
  },
}));
enableAutoUnmount(afterEach);
let sip;
const pendingResponse = {
  data: {
    items: [
      {
        id: 11,
        account_id: 1,
        account_user_id: 9,
        channel: 'voice',
        call_session_id: 7,
        started_at: new Date().toISOString(),
        completed_at: null,
        acw_limit_seconds: 40,
      },
    ],
    agent: { account_user_id: 9, pending_qualifications: [] },
    policy: { limits: { voice: 40, whatsapp: 50 } },
  },
};
const props = {
  accountId: 1,
  softphoneAccess: true,
  currentCallId: 7,
  calls: [{ id: 7, ani: 'LOCAL-7', status: 'connected' }],
  inboxFor: () => ({}),
  context: {
    capabilities: { operate: true },
    provider: {
      capabilities: {
        sip_webrtc: 'available',
        hold: 'available',
        transfer_blind: 'available',
      },
    },
  },
};
const store = createStore({
  getters: {
    getSelectedChat: () => ({}),
    'accounts/isFeatureEnabledonAccount': () => () => false,
  },
});

const scopedConversation = ref({
  id: 21,
  account_id: 1,
  inbox_id: 3,
  status: 'open',
  meta: { sender: {} },
});
const scopedUser = ref(9);
const scopedStore = createStore({
  getters: {
    getSelectedChat: () => scopedConversation.value,
    getCurrentUserID: () => scopedUser.value,
    'accounts/isFeatureEnabledonAccount': () => (_, flag) => flag === 'macros',
  },
});
const global = {
  plugins: [store],
  stubs: {
    Dialog: { methods: { open() {}, close() {} }, template: '<div />' },
    RouterLink: { template: '<a><slot /></a>' },
    RouterView: true,
    CallWorkspace: { name: 'CallWorkspace', template: '<div />' },
  },
};
describe('inbox native SIP action guards', () => {
  it('composes the five Voice V4 tabs and keeps script and notes in the call without duplicate SIP controls', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        inboxFor: () => ({ channel_type: 'Channel::Whatsapp' }),
      },
      global: { ...global, provide: { [GLOBAL_VOICE_SHELL]: true } },
    });
    await flushPromises();
    const tabs = wrapper.get(
      'nav[aria-label="JRC_CONTACT_CENTER.INBOX_360.WORKSPACE_TABS"]'
    );
    expect(tabs.findAll('button')).toHaveLength(5);
    expect(tabs.text()).toContain('VOICE_V4.CALL_TAB');
    expect(tabs.text()).toContain('VOICE_V4.MORE');
    expect(wrapper.get('[data-voice-script]').text()).toContain(
      'JRC_CONTACT_CENTER.INBOX_360.SCRIPT'
    );
    expect(
      wrapper.find('[data-central-voice] [data-voice-controls]').exists()
    ).toBe(false);
    expect(
      wrapper
        .find('button[aria-label="JRC_CONTACT_CENTER.INBOX_360.HANGUP"]')
        .exists()
    ).toBe(false);
  });
  it('opens the authorized SIP session centrally without requesting Contact Center state', async () => {
    CCAPI.agentState.mockClear();
    const wrapper = mount(HoyaInboxWorkspace, {
      props: { ...props, context: null, currentCallId: null },
      global,
    });
    await flushPromises();
    expect(CCAPI.agentState).not.toHaveBeenCalled();
    expect(wrapper.find('[data-testid="hoya-inbox-workspace"]').exists()).toBe(
      true
    );
    expect(openEmbeddedSoftphone(1)).toBe(true);
    await flushPromises();
    expect(wrapper.get('[data-central-voice]').isVisible()).toBe(true);
    await wrapper.get('[data-voice-action="MUTE"]').trigger('click');
    expect(sip.setMuted).toHaveBeenCalledWith(true);
    expect(CCAPI.qualifications).not.toHaveBeenCalled();
    expect(sip.initialize).not.toHaveBeenCalled();
    expect(sip.connect).not.toHaveBeenCalled();
  });
  it('does not operate a selected native record when its Contact Center permission is denied', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        context: { ...props.context, capabilities: { operate: false } },
      },
      global,
    });
    await flushPromises();
    wrapper.findComponent({ name: 'CallWorkspace' }).vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    const mute = wrapper.get('[data-voice-action="MUTE"]');
    expect(mute.attributes('disabled')).toBeDefined();
    await mute.trigger('click');
    expect(sip.setMuted).not.toHaveBeenCalled();
  });
  it('reports a conversation load failure and emits an explicit retry without operating SIP', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        currentCallId: null,
        calls: [],
        conversationError: true,
      },
      global,
    });
    await flushPromises();
    const alert = wrapper.get('[role="alert"]');
    expect(alert.text()).toContain('CHAT_LIST.LOAD_ERROR');
    await alert.get('button').trigger('click');
    expect(wrapper.emitted('retryConversations')).toEqual([[]]);
    expect(sip.initialize).not.toHaveBeenCalled();
    expect(sip.connect).not.toHaveBeenCalled();
    expect(sip.answer).not.toHaveBeenCalled();
  });

  it('does not invent a ringing state or elapsed time for an unknown call', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: { ...props, currentCallId: 99, calls: [] },
      global,
    });
    await flushPromises();
    const header = wrapper
      .get('[data-testid="interaction-workspace"]')
      .get('header');
    expect(header.text()).toContain('JRC_CONTACT_CENTER.INBOX.TITLE');
    expect(header.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX_360.CALL_STATES.ringing'
    );
    expect(header.text()).not.toContain('00:00:00');
  });
  beforeEach(() => {
    localStorage.clear();
    scopedUser.value = 9;
    scopedConversation.value = {
      id: 21,
      account_id: 1,
      inbox_id: 3,
      status: 'open',
      meta: { sender: {} },
    };
    sip = {
      accountId: ref(1),
      callId: ref('native-7'),
      incoming: ref(false),
      hasCall: ref(true),
      established: ref(true),
      held: ref(false),
      muted: ref(false),
      holdPending: ref(false),
      errorMessage: ref(''),
      credential: ref({ extension: '1410' }),
      configured: ref(true),
      registered: ref(true),
      connecting: ref(false),
      extensionEnabled: ref(true),
      remoteNumber: ref('1410'),
      duration: ref('03:27'),
      destination: ref(''),
      sessionState: ref('Established'),
      answer: vi.fn(),
      hangup: vi.fn(),
      reject: vi.fn(),
      setMuted: vi.fn(),
      setHold: vi.fn(),
      initialize: vi.fn(),
      connect: vi.fn(),
    };
    useSipWebphone.mockReturnValue(sip);
    CCAPI.qualifications.mockResolvedValue({
      data: {
        items: [],
        agent: { account_user_id: 9, pending_qualifications: [] },
        policy: { limits: { voice: 40, whatsapp: 50 } },
      },
    });
    CCAPI.agentState.mockResolvedValue({
      data: { item: { state: 'available' } },
    });
  });

  it('gives Branef chats the full column and groups history and files under overview', async () => {
    scopedConversation.value.meta.sender.id = 44;
    scopedConversation.value.branef_resolution = {
      enabled: true,
      protocol: 'JRC-21-77',
      history: [
        { protocol: 'JRC-21-77', closed: false },
        { protocol: 'JRC-21-66', closed: true, ticket: 123 },
      ],
    };
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        branefWorkspace: true,
        context: null,
        currentCallId: null,
        currentConversationId: 21,
        conversations: [scopedConversation.value],
      },
      global: {
        ...global,
        plugins: [scopedStore],
        stubs: { ...global.stubs, InboxConversationTools: true },
      },
    });
    await flushPromises();
    expect(wrapper.find('[data-testid="customer-column"]').exists()).toBe(
      false
    );
    const buttons = wrapper.get('nav').findAll('button');
    expect(buttons).toHaveLength(2);
    await buttons[1].trigger('click');
    const overview = wrapper.get('[data-testid="branef-overview"]');
    expect(overview.text()).toContain('JRC-21-77');
    expect(overview.text()).toContain('JRC-21-66');
    expect(overview.text()).toContain('#123');
    const history = overview.find('[data-protocol="JRC-21-66"]');
    expect(history.exists()).toBe(true);
    const read = vi.spyOn(ConversationApi, 'branefProtocol').mockResolvedValue({
      data: {
        protocol: 'JRC-21-66',
        outcome: 'inactivity',
        messages: [{ id: 66, role: 'customer', text: 'Minha pergunta' }],
      },
    });
    await history.trigger('click');
    await flushPromises();
    expect(read).toHaveBeenCalledWith(21, 'JRC-21-66', null);
    expect(overview.text()).toContain('Minha pergunta');
    expect(history.attributes('aria-expanded')).toBe('true');
    await history.trigger('click');
    expect(overview.text()).not.toContain('Minha pergunta');
    read.mockRestore();
    await wrapper
      .get('[data-conversation-tool="shared_files"]')
      .trigger('click');
    expect(
      wrapper.getComponent({ name: 'InboxConversationTools' }).props('tool')
    ).toBe('shared_files');
    await wrapper.setProps({ currentConversationId: 23 });
    expect(wrapper.text()).not.toContain('JRC-21-66');
    await wrapper.setProps({ branefWorkspace: false });
    expect(wrapper.find('[data-testid="customer-column"]').exists()).toBe(true);
  });

  it('continues GLPI links only in the open overview and discards late dialogue', async () => {
    scopedConversation.value.meta.sender.id = 44;
    scopedConversation.value.branef_resolution = {
      enabled: true,
      next_link_id: '25',
      history: [{ protocol: 'JRC-21-77', closed: true }],
    };
    const links = vi
      .spyOn(ConversationApi, 'branefProtocolLinks')
      .mockResolvedValueOnce({ data: { tickets: {}, next_link_id: '50' } })
      .mockResolvedValueOnce({ data: { tickets: { 'JRC-21-77': 8109 } } });
    let finish;
    const detail = vi
      .spyOn(ConversationApi, 'branefProtocol')
      .mockImplementation(
        () =>
          new Promise(resolve => {
            finish = resolve;
          })
      );
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        branefWorkspace: true,
        context: null,
        currentCallId: null,
        currentConversationId: 21,
        conversations: [scopedConversation.value],
      },
      global: { ...global, plugins: [scopedStore] },
    });
    await flushPromises();
    expect(links).not.toHaveBeenCalled();
    await wrapper.get('nav').findAll('button')[1].trigger('click');
    await flushPromises();
    expect(links.mock.calls).toEqual([
      [21, '25'],
      [21, '50'],
    ]);
    expect(wrapper.text()).toContain('GLPI #8109');
    await wrapper.get('[data-protocol="JRC-21-77"]').trigger('click');
    await wrapper.setProps({ currentConversationId: 23 });
    finish({
      data: {
        protocol: 'JRC-21-77',
        messages: [{ id: 77, text: 'Old issue' }],
      },
    });
    await flushPromises();
    expect(wrapper.text()).not.toContain('Old issue');
    expect(wrapper.text()).not.toContain('GLPI #8109');
    links.mockRestore();
    detail.mockRestore();
  });

  it('loads authorized history when a live event supplies only one protocol', async () => {
    scopedConversation.value.meta.sender.id = 44;
    scopedConversation.value.branef_resolution = {
      enabled: true,
      protocol: 'JRC-21-77',
      state: 'confirmed',
    };
    const dispatch = vi
      .spyOn(scopedStore, 'dispatch')
      .mockImplementationOnce(async () => {
        scopedConversation.value.branef_resolution.history = [
          { protocol: 'JRC-21-77', closed: true, ticket: 200 },
          { protocol: 'JRC-21-66', closed: true, ticket: 123 },
        ];
        return scopedConversation.value;
      });
    try {
      const wrapper = mount(HoyaInboxWorkspace, {
        props: {
          ...props,
          branefWorkspace: true,
          context: null,
          currentCallId: null,
          currentConversationId: 21,
          conversations: [scopedConversation.value],
        },
        global: {
          ...global,
          plugins: [scopedStore],
          stubs: { ...global.stubs, InboxConversationTools: true },
        },
      });
      await flushPromises();
      expect(dispatch).not.toHaveBeenCalled();
      await wrapper.get('nav').findAll('button')[1].trigger('click');
      await flushPromises();
      expect(dispatch).toHaveBeenCalledWith('getConversation', 21);
      const overview = wrapper.get('[data-testid="branef-overview"]');
      expect(overview.text()).toContain('GLPI #200');
      expect(overview.text()).toContain('JRC-21-66');
      await wrapper.get('[data-overview-protocols]').trigger('click');
      expect(dispatch).toHaveBeenCalledTimes(1);
      await wrapper.setProps({ currentConversationId: 23 });
      expect(wrapper.text()).not.toContain('GLPI #200');
    } finally {
      dispatch.mockRestore();
    }
  });

  it('can retry a partial update without caching a ticket after an access change', async () => {
    scopedConversation.value.meta.sender.id = 44;
    scopedConversation.value.branef_resolution = {
      enabled: true,
      protocol: 'JRC-21-77',
      history: [{ protocol: 'JRC-21-77', closed: false, ticket: 200 }],
    };
    const dispatch = vi
      .spyOn(scopedStore, 'dispatch')
      .mockResolvedValueOnce(null)
      .mockImplementationOnce(async () => {
        scopedConversation.value.branef_resolution.history = [];
        return scopedConversation.value;
      });
    try {
      const wrapper = mount(HoyaInboxWorkspace, {
        props: {
          ...props,
          branefWorkspace: true,
          context: null,
          currentCallId: null,
          currentConversationId: 21,
          conversations: [scopedConversation.value],
        },
        global: {
          ...global,
          plugins: [scopedStore],
          stubs: { ...global.stubs, InboxConversationTools: true },
        },
      });
      await flushPromises();
      await wrapper.get('nav').findAll('button')[1].trigger('click');
      const overview = wrapper.get('[data-testid="branef-overview"]');
      expect(overview.text()).toContain('GLPI #200');
      expect(dispatch).not.toHaveBeenCalled();
      scopedConversation.value.branef_resolution = {
        enabled: true,
        protocol: 'JRC-21-77',
      };
      await flushPromises();
      expect(overview.text()).not.toContain('GLPI #200');
      expect(dispatch).toHaveBeenCalledTimes(1);
      await overview.get('[role="status"] button').trigger('click');
      await flushPromises();
      expect(dispatch).toHaveBeenCalledTimes(2);
      expect(overview.find('[role="status"]').exists()).toBe(false);
      expect(overview.text()).not.toContain('JRC-21-77');
    } finally {
      dispatch.mockRestore();
    }
  });

  it('keeps BRANEF shortcuts mounted across tools and returns to the same chat without reopening 360', async () => {
    scopedConversation.value.meta.sender.id = 44;
    const openCustomer = vi.fn();
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        branefWorkspace: true,
        context: null,
        currentCallId: null,
        currentConversationId: 21,
        conversations: [scopedConversation.value],
      },
      global: {
        ...global,
        plugins: [scopedStore],
        stubs: {
          ...global.stubs,
          Dialog: {
            methods: { open: openCustomer, close() {} },
            template: '<div />',
          },
          RouterView: { template: '<textarea data-draft></textarea>' },
          InboxConversationTools: true,
        },
      },
    });
    await flushPromises();
    const navSelector = '[data-testid="branef-overview-nav"]';
    const [chat, overview] = wrapper.get('nav').findAll('button');
    expect(wrapper.find(navSelector).exists()).toBe(false);
    await wrapper.get('[data-draft]').setValue('draft');
    await overview.trigger('click');
    let bar = wrapper.get(navSelector);
    expect(bar.element.parentElement).toBe(wrapper.get('main').element);
    expect(
      bar
        .findAll('[data-conversation-tool]')
        .map(b => b.attributes('data-conversation-tool'))
    ).toEqual([
      'shared_files',
      'contact_notes',
      'conversation_actions',
      'previous_conversation',
    ]);
    const switchTo = async key => {
      const button = bar.get(`[data-conversation-tool="${key}"]`);
      await button.trigger('click');
      expect(wrapper.get(navSelector).element).toBe(bar.element);
      expect(button.attributes('aria-pressed')).toBe('true');
      expect(bar.findAll('button[aria-pressed="true"]')).toHaveLength(1);
      expect(overview.attributes('aria-pressed')).toBe('true');
      expect(
        wrapper.getComponent({ name: 'InboxConversationTools' }).props()
      ).toMatchObject({
        accountId: 1,
        conversationId: 21,
        tool: key,
      });
    };
    await switchTo('previous_conversation');
    await switchTo('contact_notes');
    await switchTo('conversation_actions');
    await switchTo('shared_files');
    const more = bar.get('button[aria-expanded]');
    await more.trigger('click');
    expect(more.attributes('aria-expanded')).toBe('true');
    await more.trigger('keydown', { key: 'Escape' });
    expect(more.attributes('aria-expanded')).toBe('false');
    await more.trigger('click');
    const macro = bar
      .findAll('button')
      .find(
        button => button.text() === 'CONVERSATION_SIDEBAR.ACCORDION.MACROS'
      );
    await macro.trigger('click');
    expect(more.attributes('aria-expanded')).toBe('false');
    expect(
      wrapper.getComponent({ name: 'InboxConversationTools' }).props('tool')
    ).toBe('macros');
    await switchTo('shared_files');
    await bar.get('[aria-haspopup="dialog"]').trigger('click');
    expect(openCustomer).toHaveBeenCalledOnce();
    expect(
      wrapper.getComponent({ name: 'InboxConversationTools' }).props('tool')
    ).toBe('shared_files');
    await bar.get('[data-overview-protocols]').trigger('click');
    expect(wrapper.find('[data-testid="branef-overview"]').exists()).toBe(true);
    await switchTo('previous_conversation');
    await chat.trigger('click');
    expect(wrapper.find(navSelector).exists()).toBe(false);
    expect(wrapper.get('[data-draft]').element.value).toBe('draft');
    await overview.trigger('click');
    bar = wrapper.get(navSelector);
    await switchTo('contact_notes');
    await wrapper.setProps({ currentConversationId: 23 });
    expect(wrapper.find(navSelector).exists()).toBe(false);
    expect(
      wrapper.findComponent({ name: 'InboxConversationTools' }).exists()
    ).toBe(false);
  });

  it('places the native tools after Tasks and passes only the selected Account conversation to them', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        context: null,
        currentCallId: null,
        currentConversationId: 21,
        conversations: [scopedConversation.value],
      },
      global: {
        ...global,
        plugins: [scopedStore],
        stubs: { ...global.stubs, InboxConversationTools: true },
      },
    });
    await flushPromises();
    const buttons = wrapper.get('nav').findAll('button');
    const taskIndex = buttons.findIndex(
      button =>
        button.attributes('aria-label') === 'JRC_CONTACT_CENTER.INBOX_360.TASKS'
    );
    expect(
      buttons
        .slice(taskIndex + 1)
        .map(button => button.attributes('data-conversation-tool'))
    ).toEqual(CONVERSATION_TOOLS.map(item => item.key));
    await CONVERSATION_TOOLS.reduce(async (previous, tool) => {
      await previous;
      await wrapper
        .get(`[data-conversation-tool="${tool.key}"]`)
        .trigger('click');
      expect(
        wrapper.getComponent({ name: 'InboxConversationTools' }).props()
      ).toMatchObject({ accountId: 1, conversationId: 21, tool: tool.key });
    }, Promise.resolve());
    expect(wrapper.findComponent({ name: 'RouterView' }).exists()).toBe(true);
    expect(sip.initialize).not.toHaveBeenCalled();
    await wrapper.setProps({ accountId: 2 });
    await flushPromises();
    expect(
      wrapper.findComponent({ name: 'InboxConversationTools' }).exists()
    ).toBe(false);
    expect(
      wrapper
        .get('[data-conversation-tool="contact_notes"]')
        .attributes('disabled')
    ).toBeDefined();
  });

  it('keeps conversation tools unavailable for a voice call or an empty selection', async () => {
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    wrapper.findAll('[data-conversation-tool]').forEach(button => {
      expect(button.attributes('disabled')).toBeDefined();
    });
    await wrapper.setProps({ currentCallId: null });
    await flushPromises();
    wrapper.findAll('[data-conversation-tool]').forEach(button => {
      expect(button.attributes('disabled')).toBeDefined();
    });
  });

  it('resizes with pointer and keyboard, clamps the width and isolates the saved preference by user', async () => {
    const originalWidth = window.innerWidth;
    window.innerWidth = 1920;
    const wrapper = mount(HoyaInboxWorkspace, {
      props: { ...props, context: null, currentCallId: null },
      global: { ...global, plugins: [scopedStore] },
    });
    await flushPromises();
    const separator = wrapper.get('[data-testid="attendance-list-resizer"]');
    expect(separator.attributes('aria-valuenow')).toBe('240');
    separator.element.dispatchEvent(
      new MouseEvent('pointerdown', { bubbles: true, clientX: 300, button: 0 })
    );
    separator.element.dispatchEvent(
      new MouseEvent('pointermove', { bubbles: true, clientX: 396 })
    );
    separator.element.dispatchEvent(
      new MouseEvent('pointerup', { bubbles: true })
    );
    await flushPromises();
    expect(separator.attributes('aria-valuenow')).toBe('336');
    expect(localStorage.getItem('jrc:attendance-list-width:1:9')).toBe('336');
    await separator.trigger('keydown', { key: 'End' });
    expect(separator.attributes('aria-valuenow')).toBe('480');
    await separator.trigger('keydown', { key: 'ArrowRight' });
    expect(separator.attributes('aria-valuenow')).toBe('480');
    await separator.trigger('keydown', { key: 'Home' });
    expect(separator.attributes('aria-valuenow')).toBe('192');
    await separator.trigger('keydown', { key: 'ArrowRight' });
    expect(separator.attributes('aria-valuenow')).toBe('208');
    scopedUser.value = 10;
    await flushPromises();
    expect(separator.attributes('aria-valuenow')).toBe('240');
    scopedUser.value = 9;
    await flushPromises();
    expect(separator.attributes('aria-valuenow')).toBe('208');
    await separator.trigger('dblclick');
    expect(separator.attributes('aria-valuenow')).toBe('240');
    expect(localStorage.getItem('jrc:attendance-list-width:1:9')).toBeNull();
    wrapper.unmount();
    window.innerWidth = originalWidth;
  });
  it('never initializes another phone and enables controls only for the matching native call', async () => {
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    const mute = wrapper.get('button[data-voice-action="MUTE"]');
    expect(mute.attributes('disabled')).toBeDefined();
    const nativeWorkspace = wrapper.findComponent({ name: 'CallWorkspace' });
    nativeWorkspace.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    expect(mute.attributes('disabled')).toBeUndefined();
    await mute.trigger('click');
    expect(sip.setMuted).toHaveBeenCalledWith(true);
    expect(sip.initialize).not.toHaveBeenCalled();
    expect(sip.connect).not.toHaveBeenCalled();
  });
  it('keeps SIP controls disabled for a different Account or call identifier', async () => {
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    const nativeWorkspace = wrapper.findComponent({ name: 'CallWorkspace' });
    nativeWorkspace.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-8', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    const mute = wrapper.get('button[data-voice-action="MUTE"]');
    expect(mute.attributes('disabled')).toBeDefined();
    sip.callId.value = 'native-8';
    sip.accountId.value = 2;
    await flushPromises();
    expect(mute.attributes('disabled')).toBeDefined();
    await mute.trigger('click');
    expect(sip.setMuted).not.toHaveBeenCalled();
  });
  it('does not enable provider actions with unavailable capabilities', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        context: {
          capabilities: { operate: true },
          provider: { capabilities: {} },
        },
      },
      global,
    });
    await flushPromises();
    const nativeWorkspace = wrapper.findComponent({ name: 'CallWorkspace' });
    nativeWorkspace.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    ['MUTE', 'HOLD', 'TRANSFER'].forEach(key => {
      expect(
        wrapper.get(`button[data-voice-action="${key}"]`).attributes('disabled')
      ).toBeDefined();
    });
    expect(sip.setHold).not.toHaveBeenCalled();
  });
  it('reports native SIP failure without displaying a false success', async () => {
    sip.setHold.mockRejectedValue(new Error('native failure'));
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    const nativeWorkspace = wrapper.findComponent({ name: 'CallWorkspace' });
    nativeWorkspace.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    await wrapper.get('button[data-voice-action="HOLD"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('[role="alert"]').text()).toBe(
      'JRC_CONTACT_CENTER.COMMON.ERROR'
    );
  });
  it('displays a failure stored by the native phone even when its method handles the rejection', async () => {
    sip.setHold.mockImplementation(async () => {
      sip.errorMessage.value = 'Native phone could not hold';
    });
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    const nativeWorkspace = wrapper.findComponent({ name: 'CallWorkspace' });
    nativeWorkspace.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    await wrapper.get('button[data-voice-action="HOLD"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('[role="alert"]').text()).toBe(
      'Native phone could not hold'
    );
  });

  it('requires ACW after the native hangup control and terminal confirmation', async () => {
    sip.hangup.mockImplementation(async () => {
      CCAPI.qualifications.mockResolvedValue(pendingResponse);
      sip.hasCall.value = false;
      sip.established.value = false;
    });
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    wrapper.findComponent({ name: 'CallWorkspace' }).vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    expect(wrapper.find('progress').exists()).toBe(false);
    await wrapper
      .get('button[aria-label="JRC_CONTACT_CENTER.INBOX_360.HANGUP"]')
      .trigger('click');
    await flushPromises();
    expect(wrapper.find('progress').exists()).toBe(true);
  });
  it('requires ACW when a voice call ends remotely', async () => {
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    const native = wrapper.findComponent({ name: 'CallWorkspace' });
    native.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'connected' },
      customer: { contacts: [] },
    });
    await flushPromises();
    CCAPI.qualifications.mockResolvedValue(pendingResponse);
    sip.hasCall.value = false;
    sip.established.value = false;
    native.vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'ended' },
      customer: { contacts: [] },
    });
    await flushPromises();
    expect(wrapper.find('progress').exists()).toBe(true);
  });
  it('preserves pending qualification when another incoming SIP call arrives and still permits rejection', async () => {
    CCAPI.qualifications.mockResolvedValue(pendingResponse);
    sip.incoming.value = true;
    sip.callId.value = 'native-new';
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    expect(wrapper.find('progress').exists()).toBe(true);
    const incoming = wrapper.get('[data-pending-incoming]');
    expect(incoming.text()).toContain('SOFTPHONE.INBOX.QUALIFICATION_PENDING');
    await incoming.get('button').trigger('click');
    expect(sip.reject).toHaveBeenCalledOnce();
    expect(sip.answer).not.toHaveBeenCalled();
    expect(wrapper.find('progress').exists()).toBe(true);
  });
  it('restores required tabulation when reopening an ended voice interaction', async () => {
    CCAPI.qualifications.mockResolvedValue(pendingResponse);
    const wrapper = mount(HoyaInboxWorkspace, { props, global });
    await flushPromises();
    wrapper.findComponent({ name: 'CallWorkspace' }).vm.$emit('loaded', {
      call: { id: 7, external_session_id: 'native-7', status: 'ended' },
      customer: { contacts: [] },
    });
    await flushPromises();
    expect(wrapper.find('progress').exists()).toBe(true);
  });
  it.each([
    'Channel::Email',
    'Channel::Instagram',
    'Channel::Facebook',
    'Channel::Api',
  ])('does not show Encerramento for %s', async channelType => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        currentCallId: null,
        currentConversationId: 21,
        conversations: [{ id: 21, inbox_id: 1 }],
        inboxFor: () => ({ channel_type: channelType }),
      },
      global,
    });
    await flushPromises();
    expect(wrapper.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX_360.CLOSING'
    );
  });
  it.each([
    { channel_type: 'Channel::Whatsapp' },
    { channel_type: 'Channel::TwilioSms', medium: 'whatsapp' },
  ])(
    'places Encerramento after Tasks in supported WhatsApp transport',
    async inbox => {
      const wrapper = mount(HoyaInboxWorkspace, {
        props: {
          ...props,
          currentCallId: null,
          currentConversationId: 21,
          conversations: [{ id: 21, inbox_id: 1 }],
          inboxFor: () => inbox,
        },
        global,
      });
      await flushPromises();
      const text = wrapper
        .get('nav[aria-label="JRC_CONTACT_CENTER.INBOX_360.WORKSPACE_TABS"]')
        .text();
      expect(
        text.indexOf('JRC_CONTACT_CENTER.INBOX_360.CLOSING')
      ).toBeGreaterThan(text.indexOf('JRC_CONTACT_CENTER.INBOX_360.TASKS'));
    }
  );
  it('keeps API bridges outside required tabulation even when their presentation is WhatsApp', async () => {
    const wrapper = mount(HoyaInboxWorkspace, {
      props: {
        ...props,
        currentCallId: null,
        currentConversationId: 21,
        conversations: [{ id: 21, inbox_id: 1 }],
        inboxFor: () => ({
          channel_type: 'Channel::Api',
          name: 'WhatsApp bridge',
          additional_attributes: { provider: 'evolution' },
        }),
      },
      global,
    });
    await flushPromises();
    expect(wrapper.text()).not.toContain(
      'JRC_CONTACT_CENTER.INBOX_360.CLOSING'
    );
  });

  it('filters loaded conversations and clears the restriction when access changes', async () => {
    const chat = {
      ...scopedConversation.value,
      branef_resolution_enabled: true,
    };
    const conversations = [
      { ...chat, id: 1, status: 'pending' },
      {
        ...chat,
        id: 2,
        meta: { ...chat.meta, assignee: { id: 8, name: 'Agente' } },
      },
      { ...chat, id: 3 },
    ];
    const wrapper = mount(HoyaInboxWorkspace, {
      props: { ...props, conversations, canFilterHandling: true },
      global,
    });
    const selector =
      'select[aria-label="JRC_CONTACT_CENTER.INBOX_360.HANDLING.FILTER"]';
    const ids = () =>
      wrapper
        .findComponent({ name: 'InboxChannelGroups' })
        .props('conversations')
        .map(row => row.id);
    await wrapper.get(selector).setValue('bot');
    expect(wrapper.emitted('handlingChange').at(-1)).toEqual(['bot']);
    await wrapper.setProps({ handlingFilter: 'bot' });
    expect(ids()).toEqual([1]);
    await wrapper.setProps({ handlingFilter: 'human' });
    expect(ids()).toEqual([2]);
    await wrapper.setProps({ handlingFilter: 'waiting' });
    expect(ids()).toEqual([3]);
    await wrapper.setProps({ canFilterHandling: false });
    expect(wrapper.find(selector).exists()).toBe(false);
    expect(ids()).toEqual([1, 2, 3]);
  });
});
