import { mount, flushPromises } from '@vue/test-utils';
import { ref } from 'vue';
import { vi } from 'vitest';
import LiveReports from './LiveReports.vue';
import OverviewReportFilters from './components/OverviewReportFilters.vue';
import ReportsWrapper from './components/ReportsWrapper.vue';

const get = vi.hoisted(() => vi.fn());
const reviewAttendance = vi.hoisted(() => vi.fn());
const route = { name: 'account_overview_reports', query: {} };
const getters = { getCurrentRole: 'administrator' };
const currentAccount = ref({ branef_workspace: true });
vi.mock('vuex', () => ({ useStore: () => ({ getters }) }));
const replace = vi.hoisted(() => vi.fn());
vi.mock('vue-router', () => ({
  useRoute: () => route,
  useRouter: () => ({ replace }),
}));
vi.mock('dashboard/components/ui/DatePicker/DatePicker.vue', () => ({
  default: { template: '<span />' },
}));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount, accountId: ref(3) }),
}));
vi.mock('dashboard/api/serviceDeskGlpi', () => ({
  createServiceDeskGlpiClient: () => ({ get, reviewAttendance }),
}));
vi.mock('./components/performance/PerformanceDashboard.vue', () => ({
  default: { template: '<div><slot name="operations" /><slot /></div>' },
}));
const options = {
  global: {
    stubs: {
      RouterView: true,
      RouterLink: { props: ['to'], template: '<a><slot /></a>' },
    },
  },
};
const items = [
  {
    id: 33,
    day: '2026-01-07',
    status: 5,
    agent_id: 7,
    agent: 'Ana',
    technician: 'Bia, José',
    technicians: ['Bia', 'José'],
    protocol: 'JRC-13-9',
    conversation: 13,
  },
  { id: 330, day: null, status: 1 },
];
const findButton = (page, label) =>
  page.findAll('button').find(button => button.text() === label);
beforeEach(() => {
  route.query = {};
  getters.getCurrentRole = 'administrator';
  currentAccount.value = { branef_workspace: true };
  get.mockReset();
  get
    .mockResolvedValueOnce({
      data: { branef_workspace: true, can_analyze_batch: true, entities: [] },
    })
    .mockResolvedValueOnce({ data: { items, state: 'complete' } });
});
it('warns when a period extends beyond the GLPI collection date in São Paulo', async () => {
  route.query.view = 'tickets';
  get
    .mockReset()
    .mockResolvedValueOnce({
      data: { branef_workspace: true, can_analyze_batch: true, entities: [] },
    })
    .mockResolvedValueOnce({
      data: { items, state: 'complete', collected_at: '2026-01-11T01:00:00Z' },
    });
  const page = mount(LiveReports, options);
  await flushPromises();
  expect(findButton(page, 'Recarregar dados coletados')).toBeTruthy();
  const warning = 'Chamados posteriores à coleta podem faltar';
  await page.get('[name="branef-opened-from"]').setValue('2026-01-01');
  await page.get('[name="branef-opened-until"]').setValue('2026-01-11');
  expect(page.text()).toContain(warning);
  await page.get('[name="branef-opened-until"]').setValue('2026-01-09');
  expect(page.text()).not.toContain(warning);
  expect(get).toHaveBeenCalledTimes(2);
  page.unmount();
});
it('filters all ticket history by membership, technician, number and dates', async () => {
  route.query.view = 'tickets';
  const page = mount(LiveReports, options);
  await flushPromises();
  const rows = () =>
    page
      .findAll('tbody strong')
      .map(el => el.text())
      .filter(x => x.startsWith('#'));
  expect(rows()).toEqual(['#330', '#33']);
  await page.get('[name="branef-agent"]').setValue('7');
  await page.get('[name="branef-technician"]').setValue('José');
  expect(rows()).toEqual(['#33']);
  await page.get('[name="branef-status"]').setValue('1');
  expect(rows()).toEqual([]);
  await findButton(page, 'Limpar filtros').trigger('click');
  await page.get('[name="branef-agent"]').setValue('none');
  expect(rows()).toEqual(['#330']);
  await findButton(page, 'Limpar filtros').trigger('click');
  await page.get('input[type="search"]').setValue('#33');
  expect(rows()).toEqual(['#33']);
  await page.get('[name="branef-opened-from"]').setValue('2026-01-10');
  expect(page.text()).toContain('Confira as datas');
  expect(findButton(page, 'Baixar CSV').element.disabled).toBe(true);
  page.unmount();
});
it('requests only the filtered low score on demand, keeps original CSAT and exports the matching protocol', async () => {
  route.query.view = 'tickets';
  get
    .mockReset()
    .mockResolvedValueOnce({
      data: { branef_workspace: true, can_analyze_batch: true, entities: [] },
    })
    .mockResolvedValueOnce({
      data: {
        state: 'complete',
        rubric_enabled: true,
        items: [
          {
            ...items[0],
            rating: 1,
            closed_day: '2026-03-01',
            attendance_day: '2026-02-27',
          },
          {
            ...items[0],
            rating: 2,
            id: 35,
            protocol: 'JRC-13-11',
            closed_day: '2026-02-15',
            attendance_day: '2026-01-30',
          },
          {
            ...items[0],
            rating: 5,
            id: 36,
            protocol: 'JRC-13-12',
            closed_day: '2026-03-01',
            attendance_day: '2026-02-28',
          },
        ],
      },
    });
  reviewAttendance.mockResolvedValue({
    data: {
      review: {
        quality_scope: 'single_agent',
        verified_agent: true,
        full_dialogue: true,
        quality: {
          version: 'branef_dialogue_v1',
          score: 100,
          points: 60,
          maximum: 60,
          criteria: Object.fromEntries(
            Object.entries({
              understanding: 15,
              courtesy: 10,
              clarity: 10,
              writing: 10,
              follow_through: 15,
            }).map(([key, maximum]) => [
              key,
              {
                maximum,
                points: maximum,
                message_id: 42,
                observation: 'Evidência',
              },
            ])
          ),
        },
        count: 2,
        evidence: [],
        sentiment: 'negative',
      },
    },
  });
  const page = mount(LiveReports, options);
  await flushPromises();
  await page.get('[name="branef-date-basis"]').setValue('attendance_day');
  await page.get('[name="branef-opened-from"]').setValue('2026-02-01');
  await page.get('[name="branef-opened-until"]').setValue('2026-02-28');
  expect(reviewAttendance).not.toHaveBeenCalled();
  await findButton(page, 'Revisar notas baixas (1)').trigger('click');
  await flushPromises();
  expect(reviewAttendance).toHaveBeenCalledTimes(1);
  expect(reviewAttendance.mock.calls[0].slice(0, 3)).toEqual([
    3,
    33,
    'JRC-13-9',
  ]);
  await page.get('[aria-label="Filtrar detalhes"]').setValue('excellent');
  expect(page.text()).toContain('CSAT baixo · 5/5 critérios (1)');
  await page.get('[aria-label="Filtrar detalhes"]').setValue('full');
  expect(page.text()).toContain('1/5');
  expect(page.text()).toContain('100/100');
  const click = vi
    .spyOn(HTMLAnchorElement.prototype, 'click')
    .mockImplementation(() => {});
  const createUrl = vi.fn(() => 'blob:mock');
  vi.stubGlobal('URL', {
    createObjectURL: createUrl,
    revokeObjectURL: vi.fn(),
  });
  try {
    await findButton(page, 'Baixar CSV').trigger('click');
    const csv = await new Promise(resolve => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result);
      reader.readAsText(createUrl.mock.calls[0][0]);
    });
    expect(csv).toContain('JRC-13-9');
    expect(csv).not.toContain('JRC-13-11');
    expect(csv).not.toContain('JRC-13-12');
    expect(csv).toContain('CSAT baixo · diálogo excelente');
    expect(csv).toContain('5/5 critérios atendidos · revisar com o gestor');
    expect(csv).toContain('42, 42, 42, 42, 42');
    expect(csv).not.toContain('Evidência');
    await findButton(page, 'Exportar resumo por atendente JRC').trigger(
      'click'
    );
    const summary = await new Promise(resolve => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result);
      reader.readAsText(createUrl.mock.calls[1][0]);
    });
    expect(summary).toContain('Ana');
    expect(summary).toContain('Início no JRC');
    expect(summary).toContain('CSAT positivo');
    expect(summary).toContain('5/5');
    expect(summary).not.toContain('JRC-13-9');
  } finally {
    click.mockRestore();
    vi.unstubAllGlobals();
    page.unmount();
  }
});
it('checks local and source GLPI permissions separately without executing an operation', async () => {
  route.query.view = 'tickets';
  get.mockResolvedValueOnce({
    data: {
      operations: [
        {
          operation: 'ticket.create',
          permitted: true,
          source_checked: true,
          source_allowed: true,
        },
        {
          operation: 'ticket.update',
          permitted: false,
          source_checked: true,
          source_allowed: true,
        },
        {
          operation: 'ticket.delete',
          permitted: true,
          source_checked: false,
          source_allowed: null,
        },
      ],
    },
  });
  const page = mount(LiveReports, options);
  await flushPromises();
  await findButton(page, 'Consultar acessos do GLPI').trigger('click');
  await flushPromises();
  expect(get.mock.calls.map(call => call[1])).toEqual([
    'context',
    'branef_dashboard',
    'capabilities',
  ]);
  expect(page.text()).toContain('Com permissão no perfil (1)');
  expect(page.text()).toContain('Restritas (1)');
  expect(page.text()).toContain('Sem confirmação (1)');
  page.unmount();
});
it('organizes and searches the report catalog without requesting tickets', async () => {
  route.query.view = 'overview';
  const page = mount(LiveReports, options);
  expect(page.findAll('a')).toHaveLength(10);
  await findButton(page, 'Pessoas').trigger('click');
  expect(page.findAll('a')).toHaveLength(2);
  await page.get('input[type="search"]').setValue('agentes');
  expect(page.findAll('a')).toHaveLength(1);
  await page.get('input[type="search"]').setValue('ausente');
  expect(page.text()).toContain('Nenhum relatório');
  expect(get).not.toHaveBeenCalled();
  page.unmount();
});
it('does not expose BRANEF ticket data by changing the route', async () => {
  route.query.view = 'tickets';
  const wrapper = mount(ReportsWrapper, options);
  expect(wrapper.findAll('a').map(a => a.text())).toEqual([
    'Desempenho da operação',
    'Painel operacional BRANEF',
    'Atendimento do bot',
  ]);
  wrapper.unmount();
  getters.getCurrentRole = 'agent';
  expect(mount(ReportsWrapper, options).text()).not.toContain(
    'Painel operacional BRANEF'
  );
  mount(LiveReports, options);
  getters.getCurrentRole = 'administrator';
  currentAccount.value = { branef_workspace: false };
  mount(LiveReports, options);
  await flushPromises();
  expect(get).not.toHaveBeenCalled();
});
it.each([
  ['complete', 'Fora da última coleta'],
  ['partial', 'Aguardando coleta'],
])(
  'distinguishes missing tickets when GLPI coverage is %s',
  async (state, label) => {
    route.query.view = 'bot';
    const item = {
      outcome: 'human',
      protocol: 'JRC-7-202',
      conversation: 7,
      ticket: 802,
      indexed: false,
      started_at: new Date().toISOString(),
    };
    get
      .mockReset()
      .mockResolvedValueOnce({
        data: { branef_workspace: true, can_analyze_batch: true },
      })
      .mockResolvedValueOnce({
        data: { items: [item], observed_at: item.started_at, state },
      });
    const page = mount(LiveReports, options);
    await flushPromises();
    expect(page.get('tbody tr').text()).toContain(label);
    await page.get('[name="bot-queue"]').setValue(label);
    expect(page.get('tbody tr').text()).toContain('#802');
    page.unmount();
  }
);

it('counts protocols without a GLPI ticket and splits customer wait from bot solutions', async () => {
  route.query.view = 'bot';
  const itemsBot = ['resolved', 'inactive', 'waiting', 'human', 'active'].map(
    (outcome, index) => ({
      outcome,
      protocol: 'JRC-33-' + (101 + index),
      conversation: 33,
      customer: 'Ana',
      contact_id: 1,
      stage: 'menu',
      started_at: new Date().toISOString(),
      ticket: index < 2 ? 801 + index : null,
      indexed: index === 0,
      queues: index === 0 ? ['Suporte do bot', 'Suporte N3'] : null,
    })
  );
  get
    .mockReset()
    .mockResolvedValueOnce({
      data: { branef_workspace: true, can_analyze_batch: true },
    })
    .mockResolvedValueOnce({
      data: { items: itemsBot, observed_at: new Date().toISOString() },
    });
  const page = mount(LiveReports, options);
  await flushPromises();
  expect(get.mock.calls[1].slice(0, 3)).toEqual([
    3,
    'branef_dashboard',
    { view: 'bot' },
  ]);
  const rows = () => page.findAll('tbody tr');
  expect(rows()).toHaveLength(5);
  await page.get('[name="bot-status"]').setValue('resolved');
    expect(rows()[0].text()).toContain('Encerrados pelo cliente na URA');
  expect(page.text()).toContain('Suporte do bot');
  await page.get('[name="bot-queue"]').setValue('Suporte do bot');
  expect(page.text()).toContain('JRC-33-101');
  await page.get('[name="bot-queue"]').setValue('Suporte N3');
  expect(rows()).toHaveLength(1);
  expect(rows()[0].text()).toContain('Suporte do bot, Suporte N3');
  expect(page.text()).not.toContain('JRC-33-102');
  await page.get('[name="bot-queue"]').setValue('');
  expect(rows()).toHaveLength(1);
  expect(rows()[0].text()).toContain('#801');
  await page.get('[name="bot-status"]').setValue('inactive');
    expect(rows()[0].text()).toContain('Encerrados por inatividade');
  expect(page.text()).toContain('Aguardando coleta');
  expect(rows()[0].text()).toContain('#802');
  await page.get('[name="bot-status"]').setValue('waiting');
  expect(rows()[0].text()).toContain('JRC-33-103');
  await page.get('[name="bot-search"]').setValue('JRC-33-101');
  expect(rows()).toHaveLength(0);
  await findButton(page, 'Limpar filtros').trigger('click');
  expect(rows()).toHaveLength(5);
  await page.get('[name="bot-from"]').setValue('2099-01-01');
  expect(rows()).toHaveLength(0);
  page.unmount();
});
it.each(['bot', 'tickets', 'overview'])(
  'keeps the requested %s tab while account permissions are loading',
  view => {
    route.query = { view };
    replace.mockClear();
    const page = mount(OverviewReportFilters, {
      global: { mocks: { $t: key => key }, stubs: { ToggleSwitch: true } },
    });
    if (view === 'overview') {
      expect(replace).toHaveBeenCalledWith({
        query: expect.objectContaining({ from: expect.any(Number) }),
      });
    } else {
      expect(replace).not.toHaveBeenCalled();
    }
    page.unmount();
  }
);
it('blocks the bot tab outside the BRANEF administrator scope', async () => {
  route.query.view = 'bot';
  getters.getCurrentRole = 'agent';
  mount(LiveReports, options);
  currentAccount.value = { branef_workspace: false };
  getters.getCurrentRole = 'administrator';
  mount(LiveReports, options);
  await flushPromises();
  expect(get).not.toHaveBeenCalled();
});
it('does not request rows when the service desk denies batch analysis', async () => {
  route.query.view = 'tickets';
  get.mockReset().mockResolvedValue({
    data: { branef_workspace: true, can_analyze_batch: false },
  });
  const page = mount(LiveReports, options);
  await flushPromises();
  expect(page.get('[role="alert"]').text()).toContain('Dados indisponíveis');
  expect(get).toHaveBeenCalledTimes(1);
  page.unmount();
});
