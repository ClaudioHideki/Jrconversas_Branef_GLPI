import {
  enableAutoUnmount,
  flushPromises,
  shallowMount,
  config,
} from '@vue/test-utils';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import ResolveAction from './ResolveAction.vue';
import { useAlert } from 'dashboard/composables';
import ConversationApi from 'dashboard/api/inbox/conversation';
import { ref } from 'vue';

const chat = ref();
const account = ref(1);
const dispatch = vi.fn();
enableAutoUnmount(afterEach);
config.global.stubs.BranefCategoryPicker = false;

vi.mock('dashboard/api/inbox/conversation', () => ({
  default: { branefResolution: vi.fn() },
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/composables/useKeyboardEvents', () => ({
  useKeyboardEvents: vi.fn(),
}));
vi.mock('dashboard/composables/emitter', () => ({ useEmitter: vi.fn() }));
vi.mock('dashboard/composables/useConversationRequiredAttributes', () => ({
  useConversationRequiredAttributes: () => ({}),
}));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ commit: vi.fn(), dispatch }),
  useMapGetter: key =>
    ({ getSelectedChat: chat, getCurrentAccountId: account })[key],
}));

beforeEach(() => {
  account.value = 1;
  chat.value = {
    id: 11,
    account_id: 1,
    inbox_id: 8,
    status: 'open',
    branef_resolution: { enabled: true },
  };
  HTMLDialogElement.prototype.showModal = vi.fn();
  HTMLDialogElement.prototype.close = vi.fn();
});

it.each([
  ['onCmdOpenBranefTicket', 401, 'vínculo operacional'],
  ['onCmdResolveConversation', 403, 'vínculo operacional'],
  ['onCmdOpenBranefTicket', 500, 'abrir o formulário do chamado'],
  ['onCmdResolveConversation', 500, 'abrir o formulário de resolução'],
])(
  'explains preview failure for %s (%i) without submitting',
  async (action, status, text) => {
    ConversationApi.branefResolution.mockRejectedValueOnce({
      response: { status },
    });
    const requestClosing = vi.fn();
    const wrapper = shallowMount(ResolveAction, { props: { requestClosing } });
    await wrapper.vm.$.setupState[action]();
    expect(useAlert).toHaveBeenCalledWith(expect.stringContaining(text));
    expect(ConversationApi.branefResolution).toHaveBeenCalledOnce();
    expect(ConversationApi.branefResolution).toHaveBeenCalledWith(11);
    expect(requestClosing).not.toHaveBeenCalled();
    expect(HTMLDialogElement.prototype.showModal).not.toHaveBeenCalled();
  }
);

it.each(['onCmdResolveConversation', 'onCmdOpenBranefTicket'])(
  'offers only a local closure for a reopened, confirmed protocol via %s',
  async action => {
    ConversationApi.branefResolution.mockResolvedValueOnce({
      data: {
        enabled: true,
        finish_reopened: true,
        protocol: 'JRC-11-101',
        remote_id: 7756,
        routes: [],
      },
    });
    const wrapper = shallowMount(ResolveAction);
    await wrapper.vm.$.setupState[action]();
    await flushPromises();
    expect(wrapper.get('form').text()).toContain('7756');
    expect(wrapper.find('form input').exists()).toBe(false);
    expect(ConversationApi.branefResolution).toHaveBeenCalledOnce();
    ConversationApi.branefResolution.mockResolvedValueOnce({
      data: { current_status: 'resolved', protocol: 'JRC-11-101' },
    });
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(11, {
      intent: 'finish_reopened',
      protocol: 'JRC-11-101',
    });
  }
);

it('fills the subject from the selected category without overriding agent edits', async () => {
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: {
      enabled: true,
      linked: false,
      route_index: 0,
      routes: [
        { index: 0, label: 'A', facets: { subject: 'Acesso' } },
        { index: 1, label: 'B', facets: { subject: 'Cadastro' } },
      ],
    },
  });
  const wrapper = shallowMount(ResolveAction);
  const vm = wrapper.vm.$.setupState;
  await vm.onCmdResolveConversation();
  await flushPromises();
  expect(wrapper.get('form input[maxlength="200"]').element.value).toBe(
    'Acesso'
  );
  vm.branefRoute = 1;
  await flushPromises();
  expect(vm.branefSubject).toBe('Cadastro');
  await wrapper.get('input[maxlength="200"]').setValue('Assunto editado');
  vm.branefRoute = 0;
  await flushPromises();
  expect(vm.branefSubject).toBe('Assunto editado');
  await wrapper.get('input[maxlength="200"]').setValue('');
  expect(wrapper.get('form').text()).toContain('Informe o assunto');
});

it('opens a new ticket without asking the generic conversation closer', async () => {
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: {
      enabled: true,
      linked: false,
      configuration_id: 7,
      subject: 'Synthetic',
      requires_requester: true,
      protocol: 'JRC-11-101',
      route_index: 1,
      escalation_groups: [{ id: 3, name: 'Suporte N3' }],
      routes: [
        {
          index: 1,
          label: 'Synthetic route',
          entity_id: 11,
          priority: 4,
          facets: { system: 'PGCP', location: 'SESAB' },
          selectors: { reason: 'bug', system: 'pgcp', severity: 'high' },
        },
      ],
    },
  });
  const wrapper = shallowMount(ResolveAction);
  await wrapper.vm.$.setupState.onCmdOpenBranefTicket();
  expect(wrapper.text()).toContain('Suporte N3');
  expect(wrapper.text()).toContain('SESAB');
  expect(wrapper.text()).toContain('#11');
  expect(wrapper.text()).toContain('Alta');
  expect(wrapper.text()).toContain('Incidente');
  expect(wrapper.get('textarea').element.value).toContain('Secretaria');
  expect(wrapper.get('textarea').element.value).toContain('Link do erro');
  await wrapper.get('form').trigger('submit');
  expect(ConversationApi.branefResolution).toHaveBeenCalledTimes(1);
  await wrapper.get('input[type=email]').setValue('client@example.org');
  await wrapper.get('textarea').setValue('Synthetic bug report');
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: { current_status: 'snoozed' },
  });
  await wrapper.get('form').trigger('submit');
  expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(
    11,
    expect.objectContaining({
      intent: 'plan',
      route_index: 1,
      protocol: 'JRC-11-101',
      requester_email: 'client@example.org',
      escalation_group_id: 3,
    })
  );
  expect(dispatch).not.toHaveBeenCalledWith('toggleStatus', expect.anything());
});

it('requires a return email for N3 even on anonymous routes and masks the document', async () => {
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: {
      enabled: true,
      configuration_id: 7,
      requires_requester: true,
      requester_document: 'CNPJ •••• 1234',
      protocol: 'JRC-11-101',
      route_index: 0,
      subject: 'Synthetic',
      escalation_groups: [{ id: 3, name: 'Suporte N3' }],
      routes: [{ index: 0, label: 'Synthetic', email_optional: true }],
    },
  });
  const wrapper = shallowMount(ResolveAction);
  await wrapper.vm.$.setupState.onCmdOpenBranefTicket();
  expect(wrapper.get('input[type=email]').element.required).toBe(true);
  await wrapper.get('input[type=email]').setValue('client@example.org');
  expect(wrapper.text()).toContain('CNPJ •••• 1234');
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: { current_status: 'resolved' },
  });
  await wrapper.get('form').trigger('submit');
  expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(
    11,
    expect.objectContaining({
      intent: 'plan',
      requester_email: 'client@example.org',
    })
  );
});

it.each(['sisvisa', 'sivisa_plus'])(
  'prepares the VISA incident script for %s',
  async system => {
    ConversationApi.branefResolution.mockResolvedValueOnce({
      data: {
        enabled: true,
        linked: false,
        configuration_id: 7,
        requires_requester: true,
        requester_email: 'client@example.org',
        protocol: 'JRC-11-101',
        subject: 'Synthetic',
        route_index: 0,
        escalation_groups: [{ id: 3, name: 'Suporte N3' }],
        routes: [
          {
            index: 0,
            label: 'VISA',
            entity_id: 15,
            priority: 6,
            selectors: { reason: 'bug', system, severity: 'critical' },
          },
        ],
      },
    });
    const wrapper = shallowMount(ResolveAction);
    await wrapper.vm.$.setupState.onCmdOpenBranefTicket();
    expect(wrapper.get('input[type=email]').element.value).toBe(
      'client@example.org'
    );
    expect(wrapper.text()).toContain('Crítica');
    const script = wrapper.get('textarea').element.value;
    [
      'Município',
      'Produção',
      'CNPJ/CPF',
      'Número do processo',
      'Resultado esperado',
    ].forEach(term => {
      expect(script).toContain(term);
    });
    expect(script).not.toMatch(/senha/i);
    await wrapper.get('form').trigger('submit');
    expect(ConversationApi.branefResolution).toHaveBeenCalledTimes(1);
  }
);

it('shows the waiting state without offering another ticket while the conversation is snoozed', () => {
  chat.value.status = 'snoozed';
  const wrapper = shallowMount(ResolveAction);
  expect(wrapper.text()).toContain('Aguardando retorno');
  expect(
    wrapper
      .findAllComponents({ name: 'Button' })
      .some(button => button.props('label') === 'Abrir chamado')
  ).toBe(false);
});

it.each([
  [null, 1],
  [1, undefined],
  [null, undefined],
  [2, 1],
])(
  'waits for matching account scope before operating (active=%s, selected=%s)',
  async (active, selected) => {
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
  }
);

it('ignores a delayed preview when a second account selects the same display ID', async () => {
  let finish;
  ConversationApi.branefResolution.mockImplementation(
    () =>
      new Promise(resolve => {
        finish = resolve;
      })
  );
  const wrapper = shallowMount(ResolveAction);
  const pending = wrapper.vm.$.setupState.onCmdResolveConversation();
  account.value = 2;
  chat.value = {
    id: 11,
    account_id: 2,
    inbox_id: 80,
    status: 'open',
    branef_resolution_enabled: false,
  };
  finish({ data: { enabled: true, protocol: 'JRC-11-101', routes: [] } });
  await pending;
  expect(wrapper.find('form').exists()).toBe(false);
  expect(HTMLDialogElement.prototype.showModal).not.toHaveBeenCalled();
});

it('hydrates the protocol from a cached row and opens the Branef resolver', async () => {
  delete chat.value.branef_resolution;
  const requestClosing = vi.fn();
  dispatch.mockImplementation(async () => {
    chat.value = {
      ...chat.value,
      branef_resolution: { enabled: true, protocol: 'JRC-11-101' },
    };
    return chat.value;
  });
  ConversationApi.branefResolution.mockResolvedValue({
    data: { enabled: true, protocol: 'JRC-11-101', routes: [] },
  });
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

it.each([false, true])(
  'retains the proposed route and lets the agent edit the subject before resolving (linked=%s)',
  async linked => {
    ConversationApi.branefResolution.mockResolvedValueOnce({
      data: {
        enabled: true,
        linked,
        configuration_id: 7,
        subject: 'Acesso e Cadastro',
        route_index: 0,
        routes: [{ index: 0, label: 'Rota A' }],
      },
    });
    const wrapper = shallowMount(ResolveAction);
    await wrapper.vm.$.setupState.onCmdResolveConversation();
    await flushPromises();
    expect(ConversationApi.branefResolution).toHaveBeenCalledTimes(1);
    expect(wrapper.getComponent({ name: 'ComboBox' }).props('modelValue')).toBe(
      0
    );
    expect(wrapper.getComponent({ name: 'ComboBox' }).props('disabled')).toBe(
      linked
    );
    await wrapper.get('input').setValue('Assunto editado');
    ConversationApi.branefResolution.mockResolvedValueOnce({
      data: { current_status: 'resolved' },
    });
    await wrapper.get('form').trigger('submit');
    expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(
      11,
      expect.objectContaining({ route_index: 0, subject: 'Assunto editado' })
    );
  }
);

it('searches the category list and submits its original route index', async () => {
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: {
      enabled: true,
      linked: false,
      configuration_id: 7,
      subject: 'Assunto de teste',
      route_index: null,
      routes: [
        { index: 4, label: 'PGCP · Dúvida · ACESSO E CADASTRO' },
        { index: 77, label: 'PGCP · BUG · CONTRATO · low' },
        { index: 111, label: 'SISVISA · Solicitação · PERFIL E ACESSO' },
      ],
    },
  });
  const wrapper = shallowMount(ResolveAction, {
    global: {
      stubs: {
        ComboBox: false,
        ComboBoxDropdown: false,
        OnClickOutside: false,
      },
    },
  });
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  const combo = wrapper.getComponent({ name: 'ComboBox' });
  combo.vm.$.setupState.toggleDropdown();
  await flushPromises();
  await combo.get('input[type="search"]').setValue('contrato');
  expect(combo.findAll('[role="option"]').map(row => row.text())).toEqual([
    'PGCP · BUG · CONTRATO · low',
  ]);
  await combo.get('[role="option"]').trigger('click');
  expect(combo.props('modelValue')).toBe(77);
  combo.vm.$.setupState.toggleDropdown();
  await flushPromises();
  await combo.get('input[type="search"]').setValue('outra busca');
  const enter = new KeyboardEvent('keydown', {
    key: 'Enter',
    bubbles: true,
    cancelable: true,
  });
  combo.get('input[type="search"]').element.dispatchEvent(enter);
  expect(enter.defaultPrevented).toBe(true);
  expect(combo.props('modelValue')).toBe(77);
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: { current_status: 'resolved' },
  });
  await wrapper.get('form').trigger('submit');
  expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(
    11,
    expect.objectContaining({ route_index: 77 })
  );
});

it('does not submit an unclassified category after replacing the native required select', async () => {
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: {
      enabled: true,
      linked: false,
      configuration_id: 7,
      subject: 'Assunto de teste',
      routes: [],
    },
  });
  const wrapper = shallowMount(ResolveAction);
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  await wrapper.get('form').trigger('submit');
  expect(ConversationApi.branefResolution).toHaveBeenCalledTimes(1);
});

it('keeps the Resolver as the first native submit button when a category is selected', async () => {
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: {
      enabled: true,
      linked: false,
      configuration_id: 7,
      subject: 'Assunto de teste',
      route_index: 77,
      routes: [{ index: 77, label: 'PGCP · BUG · CONTRATO · low' }],
    },
  });
  const wrapper = shallowMount(ResolveAction, {
    attachTo: document.body,
    global: {
      stubs: {
        ComboBox: false,
        ComboBoxDropdown: false,
        OnClickOutside: false,
        Button: false,
      },
    },
  });
  await wrapper.vm.$.setupState.onCmdResolveConversation();
  await flushPromises();
  const submitters = wrapper
    .get('form')
    .findAll('button')
    .filter(button => button.element.type === 'submit');
  expect(submitters.map(button => button.text())).toEqual(['Resolve']);
  ConversationApi.branefResolution.mockResolvedValueOnce({
    data: { current_status: 'resolved' },
  });
  submitters[0].element.click();
  await flushPromises();
  expect(ConversationApi.branefResolution).toHaveBeenLastCalledWith(
    11,
    expect.objectContaining({ route_index: 77 })
  );
});
