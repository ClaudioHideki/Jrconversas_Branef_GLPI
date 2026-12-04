import { flushPromises, shallowMount } from '@vue/test-utils';
import { beforeEach, expect, it, vi } from 'vitest';
import ResolveAction from './ResolveAction.vue';
import ConversationApi from 'dashboard/api/inbox/conversation';

vi.mock('dashboard/api/inbox/conversation', () => ({ default: { branefResolution: vi.fn() } }));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/composables/useKeyboardEvents', () => ({ useKeyboardEvents: vi.fn() }));
vi.mock('dashboard/composables/emitter', () => ({ useEmitter: vi.fn() }));
vi.mock('dashboard/composables/useConversationRequiredAttributes', () => ({
  useConversationRequiredAttributes: () => ({}),
}));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ commit: vi.fn() }),
  useStoreGetters: () => ({ getSelectedChat: { value: { id: 11, status: 'open', branef_resolution: { enabled: true } } } }),
}));

beforeEach(() => {
  HTMLDialogElement.prototype.showModal = vi.fn();
  HTMLDialogElement.prototype.close = vi.fn();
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
