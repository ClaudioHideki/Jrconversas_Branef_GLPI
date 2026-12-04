import { enableAutoUnmount, flushPromises, shallowMount } from '@vue/test-utils';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import ResolveAction from './ResolveAction.vue';
import ConversationApi from 'dashboard/api/inbox/conversation';
import { ref } from 'vue';

const chat = ref();
const account = ref(1);
const dispatch = vi.fn();
enableAutoUnmount(afterEach);

vi.mock('dashboard/api/inbox/conversation', () => ({ default: { branefResolution: vi.fn() } }));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/composables/useKeyboardEvents', () => ({ useKeyboardEvents: vi.fn() }));
vi.mock('dashboard/composables/emitter', () => ({ useEmitter: vi.fn() }));
vi.mock('dashboard/composables/useConversationRequiredAttributes', () => ({
  useConversationRequiredAttributes: () => ({}),
}));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ commit: vi.fn(), dispatch }),
  useMapGetter: key => ({ getSelectedChat: chat, getCurrentAccountId: account })[key],
}));

beforeEach(() => {
  account.value = 1;
  chat.value = { id: 11, account_id: 1, inbox_id: 8, status: 'open', branef_resolution: { enabled: true } };
  HTMLDialogElement.prototype.showModal = vi.fn();
  HTMLDialogElement.prototype.close = vi.fn();
});

it.each([
  [null, 1],
  [1, undefined],
  [null, undefined],
  [2, 1],
])('waits for matching account scope before operating (active=%s, selected=%s)', async (active, selected) => {
  account.value = active;
  chat.value.account_id = selected;
  delete chat.value.branef_resolution;
  dispatch.mockResolvedValue(null);
  const requestClosing = vi.fn();
  const wrapper = shallowMount(ResolveAction, { props: { requestClosing } });
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  wrapper.vm.$.setupState.onCmdOpenConversation();
  expect(dispatch).not.toHaveBeenCalled();
  expect(ConversationApi.branefResolution).not.toHaveBeenCalled();
  expect(requestClosing).not.toHaveBeenCalled();
  chat.value.branef_resolution_enabled = false;
  account.value = 1;
  chat.value.account_id = 1;
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  expect(requestClosing).toHaveBeenCalledOnce();
});

it('ignores a delayed preview when a second account selects the same display ID', async () => {
  let finish;
  ConversationApi.branefResolution.mockImplementation(() => new Promise(resolve => { finish = resolve; }));
  const wrapper = shallowMount(ResolveAction);
  const pending = wrapper.vm.$.setupState.onCmdResolveConversation();
  account.value = 2;
  chat.value = { id: 11, account_id: 2, inbox_id: 80, status: 'open', branef_resolution_enabled: false };
  finish({ data: { enabled: true, protocol: 'JRC-11-101', routes: [] } });
  await pending;
  expect(wrapper.find('form').exists()).toBe(false);
  expect(HTMLDialogElement.prototype.showModal).not.toHaveBeenCalled();
});

it('hydrates the protocol from a cached row and opens the Branef resolver', async () => {
  delete chat.value.branef_resolution;
  const requestClosing = vi.fn();
  dispatch.mockImplementation(async () => {
    chat.value = { ...chat.value, branef_resolution: { enabled: true, protocol: 'JRC-11-101' } };
    return chat.value;
  });
  ConversationApi.branefResolution.mockResolvedValue({ data: { enabled: true, protocol: 'JRC-11-101', routes: [] } });
  const wrapper = shallowMount(ResolveAction, { props: { requestClosing } });
  await flushPromises();
  expect(wrapper.get('strong').text()).toContain('JRC-11-101');
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  expect(ConversationApi.branefResolution).toHaveBeenCalledWith(11);
  expect(requestClosing).not.toHaveBeenCalled();
  expect(HTMLDialogElement.prototype.showModal).toHaveBeenCalledTimes(1);
});

it('keeps a cached row open when resolution eligibility cannot be loaded', async () => {
  delete chat.value.branef_resolution;
  dispatch.mockResolvedValue(null);
  const requestClosing = vi.fn();
  const wrapper = shallowMount(ResolveAction, { props: { requestClosing } });
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  expect(requestClosing).not.toHaveBeenCalled();
  expect(dispatch).not.toHaveBeenCalledWith('toggleStatus', expect.anything());
});

it('retains native closing for a row explicitly outside the configured inboxes', async () => {
  delete chat.value.branef_resolution;
  chat.value.branef_resolution_enabled = false;
  const requestClosing = vi.fn();
  const wrapper = shallowMount(ResolveAction, { props: { requestClosing } });
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  expect(requestClosing).toHaveBeenCalledOnce();
  expect(dispatch).not.toHaveBeenCalled();
  expect(ConversationApi.branefResolution).not.toHaveBeenCalled();
});

it.each([false, true])('retains the proposed route and lets the agent edit the subject before resolving (linked=%s)', async linked => {
  ConversationApi.branefResolution.mockResolvedValueOnce({ data: {
    enabled: true, linked, configuration_id: 7, subject: 'Acesso e Cadastro', route_index: 0, routes: [{ index: 0, label: 'Rota A' }],
  } });
  const wrapper = shallowMount(ResolveAction);
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  await flushPromises();
  expect(ConversationApi.branefResolution).toHaveBeenCalledTimes(1);
  expect(wrapper.get('select').element.value).toBe('0');
  await wrapper.get('input').setValue('Assunto editado');
  ConversationApi.branefResolution.mockResolvedValueOnce({ data: { current_status: 'resolved' } });
  await wrapper.get('form').trigger('submit');
  expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(11, expect.objectContaining({ route_index: 0, subject: 'Assunto editado' }));
});
