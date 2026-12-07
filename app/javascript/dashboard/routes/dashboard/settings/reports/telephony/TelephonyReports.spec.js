import { mount, flushPromises } from '@vue/test-utils';
import { reactive } from 'vue';
import TelephonyReports from './TelephonyReports.vue';
import API from 'dashboard/api/telephonyReports';

const context = vi.hoisted(() => ({ route: null, replace: vi.fn() }));
vi.mock('vue-router', () => ({
  useRoute: () => context.route,
  useRouter: () => ({ replace: context.replace }),
}));
vi.mock('dashboard/api/telephonyReports', () => ({
  default: {
    configuration: vi.fn(),
    create: vi.fn(),
    result: vi.fn(),
    export: vi.fn(),
  },
}));

const config = {
  extensions: [{ extension: '2001', name: 'Synthetic agent' }],
  timezone: 'UTC',
  today: '2026-12-07',
};
const report = {
  id: 42,
  state: 'complete',
  selection: {
    start_date: '2026-12-01',
    end_date: '2026-12-07',
    extensions: ['2001'],
  },
  fetched_at: '2026-12-07T20:00:00Z',
  coverage: [
    { extension: '2001', name: 'Synthetic agent', state: 'complete', count: 1 },
  ],
  summary: {
    total: 1,
    answered: 1,
    by_extension: {},
    by_day: {},
    by_hour: {},
    statuses: {},
    reasons: {},
  },
  count: 1,
  calls: [
    {
      extension: '2001',
      name: 'Synthetic agent',
      id: 'one',
      direction: 'local',
      status: 'answered',
    },
  ],
};

const mountPage = () =>
  mount(TelephonyReports, {
    global: {
      stubs: {
        Button: {
          props: ['label', 'disabled', 'type'],
          template:
            '<button :type="type || \'button\'" :disabled="disabled">{{ label }}</button>',
        },
        BarChart: true,
        Dialog: { template: '<div />', methods: { open() {}, close() {} } },
      },
    },
  });

beforeEach(() => {
  context.route = reactive({ params: { accountId: '3' }, query: {} });
  API.configuration.mockResolvedValue({ data: config });
  API.create.mockResolvedValue({ data: { id: 42 } });
  API.result.mockResolvedValue({ data: report });
});
afterEach(() => vi.useRealTimers());

it('does not show query controls when backend denies access', async () => {
  API.configuration.mockRejectedValue(new Error('forbidden'));
  const page = mountPage();
  await flushPromises();
  expect(page.find('form').exists()).toBe(false);
  expect(page.get('[role="alert"]').text()).toContain('acesso');
  expect(API.create).not.toHaveBeenCalled();
  page.unmount();
});

it('queries selected authorized extensions and renders the returned snapshot', async () => {
  const page = mountPage();
  await flushPromises();
  await page.get('input[type="checkbox"]').setValue(true);
  await page.get('form').trigger('submit');
  await flushPromises();
  expect(API.create).toHaveBeenCalledWith({
    start_date: '2026-12-01',
    end_date: '2026-12-07',
    extensions: ['2001'],
  });
  expect(page.text()).toContain('Registros por ramal');
  expect(page.text()).toContain('Baixar Excel');
  expect(API.result).toHaveBeenCalledWith(
    42,
    expect.objectContaining({ extensions: ['2001'], page: 1 })
  );
  page.unmount();
});

it('polls only the local job result and does not repeat provider query creation', async () => {
  vi.useFakeTimers();
  API.result
    .mockResolvedValueOnce({ data: { ...report, state: 'running' } })
    .mockResolvedValueOnce({ data: report });
  const page = mountPage();
  await flushPromises();
  await page.get('form').trigger('submit');
  await flushPromises();
  await vi.advanceTimersByTimeAsync(5000);
  expect(API.create).toHaveBeenCalledTimes(1);
  expect(API.result).toHaveBeenCalledTimes(2);
  page.unmount();
});

it('discards a prior account response after switching accounts', async () => {
  let finish;
  API.configuration.mockImplementationOnce(
    () =>
      new Promise(resolve => {
        finish = resolve;
      })
  );
  const page = mountPage();
  context.route.params.accountId = '8';
  await flushPromises();
  finish({
    data: {
      ...config,
      extensions: [{ extension: '9999', name: 'Prior tenant' }],
    },
  });
  await flushPromises();
  expect(page.text()).not.toContain('Prior tenant');
  expect(page.text()).toContain('Synthetic agent');
  page.unmount();
});
