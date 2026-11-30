import { afterEach, describe, expect, it, vi } from 'vitest';
import { flushPromises, mount } from '@vue/test-utils';
import { reactive } from 'vue';
import { createI18n } from 'vue-i18n';
import Component from './GlpiTicketAnalysis.vue';
import messages from 'dashboard/i18n/locale/en/jrcGlpi.json';

const { push } = vi.hoisted(() => ({ push: vi.fn() }));
vi.mock('vue-router', () => ({ useRouter: () => ({ push }) }));
describe('ticket analysis selection', () => {
  it('loads a scoped list without inference and passes the inclusive period only to the candidate query', async () => {
    const glpi = {
      state: reactive({ context: { entities: [] }, data: {}, loading: {} }),
      read: vi.fn(),
      discard: vi.fn(),
    };
    const wrapper = mount(Component, {
      props: { glpi },
      global: {
        plugins: [
          createI18n({
            legacy: false,
            locale: 'en',
            messages: { en: messages },
          }),
        ],
        stubs: {
          GlpiFilters: true,
          GlpiTicketSentiment: true,
          GlpiCoverage: true,
          Pagination: true,
        },
      },
    });
    expect(glpi.read).toHaveBeenCalledWith('analysisTickets', 'tickets', {
      page: 1,
      per_page: 25,
    });
    wrapper.findComponent({ name: 'GlpiFilters' }).vm.$emit('apply', {
      from: '2026-10-01',
      to: '2026-10-31',
      search: '4152',
    });
    await flushPromises();
    expect(glpi.read).toHaveBeenLastCalledWith(
      'analysisTickets',
      'sentiment/candidates',
      {
        from: '2026-10-01',
        to: '2026-11-01',
        search: '4152',
        page: 1,
        per_page: 25,
      }
    );
    const count = glpi.read.mock.calls.length;
    wrapper
      .findComponent({ name: 'GlpiFilters' })
      .vm.$emit('apply', { from: '2026-10-01' });
    await flushPromises();
    expect(glpi.read).toHaveBeenCalledTimes(count);
    expect(wrapper.find('[role="alert"]').exists()).toBe(true);
    expect(
      wrapper.findComponent({ name: 'GlpiTicketSentiment' }).exists()
    ).toBe(false);
    wrapper.unmount();
  });
});

describe('selected ticket actions', () => {
  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });
  const button = (wrapper, label) =>
    wrapper.findAll('button').find(item => item.text() === label);
  const captureDownload = () => {
    const files = [];
    vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {});
    vi.stubGlobal(
      'URL',
      class extends URL {
        static createObjectURL(file) {
          files.push(file);
          return 'blob:report';
        }

        static revokeObjectURL() {}
      }
    );
    return files;
  };
  const readFile = file =>
    new Promise(resolve => {
      const reader = new FileReader();
      reader.onload = () => resolve(reader.result);
      reader.readAsText(file);
    });
  const setup = (canAnalyzeBatch = false) => {
    const state = reactive({
      context: { entities: [], can_analyze_batch: canAnalyzeBatch },
      data: {
        analysisTickets: {
          items: [
            { id: 22, title: 'Two' },
            { id: 11, title: 'One' },
          ],
          meta: { total: canAnalyzeBatch ? 120 : 2 },
          coverage: { state: 'complete' },
        },
      },
      loading: {},
      errors: {},
    });
    const glpi = {
      state,
      session: { accountId: { value: '3' } },
      read: vi.fn(),
      discard: vi.fn(),
      API: {
        get: vi.fn(async () => ({ batch: null })),
        startSentimentBatch: vi.fn(async () => ({
          batch: {
            id: '44',
            state: 'queued',
            counts: { queued: 120 },
            total: 120,
            processed: 0,
            filters: { from: '2026-10-01', to: '2026-12-01' },
          },
        })),
        analyzeSentiment: vi.fn(async (_account, id) => ({
          analysis: { ticket_id: Number(id), status: 'no_public_text' },
        })),
      },
      run: vi.fn(async (_key, action) =>
        action('3', new AbortController().signal)
      ),
    };
    const wrapper = mount(Component, {
      props: {
        glpi,
        initialFilters: canAnalyzeBatch
          ? { from: '2026-10-01', to: '2026-11-30' }
          : {},
      },
      global: {
        plugins: [
          createI18n({
            legacy: false,
            locale: 'en',
            messages: { en: messages },
          }),
        ],
        stubs: {
          teleport: true,
          GlpiFilters: true,
          GlpiTicketSentiment: true,
          GlpiCoverage: true,
          Pagination: true,
          GlpiBadge: true,
          Button: {
            props: ['label', 'disabled'],
            template: '<button :disabled="disabled">{{label}}</button>',
          },
        },
      },
    });
    return { wrapper, glpi, state };
  };
  it('starts a server batch for the whole filter without sending visible page IDs', async () => {
    const { wrapper, glpi } = setup(true);
    await flushPromises();
    await wrapper
      .findAll('button')
      .find(item => item.text() === 'Analisar todos do filtro (120)')
      .trigger('click');
    await flushPromises();
    expect(glpi.API.startSentimentBatch).toHaveBeenCalledWith(
      '3',
      { from: '2026-10-01', to: '2026-12-01' },
      expect.any(AbortSignal)
    );
    expect(glpi.API.analyzeSentiment).not.toHaveBeenCalled();
    wrapper.unmount();
  });
  it('opens the real JRC ticket and analyzes selected IDs sequentially without asking for dates', async () => {
    const { wrapper, glpi } = setup();
    push.mockClear();
    await wrapper
      .findAll('button')
      .find(b => b.text() === 'Abrir chamado')
      .trigger('click');
    expect(push).toHaveBeenCalledWith(
      expect.objectContaining({ params: { accountId: '3', ticketId: 22 } })
    );
    await wrapper.get('input[type="checkbox"]').setValue(true);
    await wrapper
      .findAll('button')
      .find(b => b.text() === 'Analisar chamados (2)')
      .trigger('click');
    await flushPromises();
    expect(
      glpi.API.analyzeSentiment.mock.calls.map(c => c.slice(0, 3))
    ).toEqual([
      ['3', '22', { scope: 'ticket' }],
      ['3', '11', { scope: 'ticket' }],
    ]);
    const dialog = wrapper.get('dialog');
    const report = dialog.get('[data-testid="analysis-report-list"]').text();
    expect(report.indexOf('#11')).toBeLessThan(report.indexOf('#22'));
    wrapper.unmount();
  });
  it('discards late batch results when the authorized context changes', async () => {
    const { wrapper, glpi, state } = setup();
    let finish;
    glpi.run.mockImplementation(
      () =>
        new Promise(resolve => {
          finish = resolve;
        })
    );
    await wrapper.get('input[type="checkbox"]').setValue(true);
    await wrapper
      .findAll('button')
      .find(b => b.text() === 'Analisar chamados (2)')
      .trigger('click');
    state.context = { entities: [] };
    await flushPromises();
    finish({ analysis: { ticket_id: 22, status: 'no_public_text' } });
    await flushPromises();
    expect(wrapper.find('[data-testid="analysis-report-list"]').exists()).toBe(
      false
    );
    expect(glpi.run).toHaveBeenCalledTimes(1);
    wrapper.unmount();
  });
  it('downloads only the current selection, reanalyzing common IDs and retaining choices across pages', async () => {
    const { wrapper, state, glpi } = setup();
    const files = captureDownload();
    await wrapper.get('input[value="22"]').setValue(true);
    await button(wrapper, 'Analisar chamados (1)').trigger('click');
    await flushPromises();
    await button(wrapper, 'Baixar relatório HTML').trigger('click');
    expect(files).toHaveLength(1);
    const single = await readFile(files[0]);
    expect(single).toContain('#22');
    expect(single).not.toContain('#11');
    const dialog = wrapper.get('dialog');
    await dialog.get('header button').trigger('click');
    wrapper
      .getComponent({ name: 'Pagination' })
      .vm.$emit('update:current-page', 2);
    await flushPromises();
    expect(glpi.read).toHaveBeenLastCalledWith('analysisTickets', 'tickets', {
      page: 2,
      per_page: 25,
    });
    state.data.analysisTickets.items = [{ id: 33, title: 'Third' }];
    await flushPromises();
    await wrapper.get('input[value="33"]').setValue(true);
    let finish;
    glpi.API.analyzeSentiment.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          finish = resolve;
        })
    );
    glpi.API.analyzeSentiment.mockResolvedValueOnce(null);
    await button(wrapper, 'Analisar chamados (2)').trigger('click');
    await flushPromises();
    expect(button(wrapper, 'Baixar relatório HTML').element.disabled).toBe(
      true
    );
    expect(
      wrapper.get('[data-testid="analysis-report-list"]').text()
    ).toContain('0 de 2 chamados processados');
    expect(
      wrapper.get('[data-testid="analysis-report-list"]').findAll('tbody tr')
    ).toHaveLength(0);
    finish({ analysis: { ticket_id: 22, status: 'no_public_text' } });
    await flushPromises();
    const report = wrapper.get('[data-testid="analysis-report-list"]');
    expect(report.findAll('tbody tr')).toHaveLength(2);
    expect(report.text()).toContain('Falhas: 1');
    expect(report.findAll('th').map(column => column.text())).toEqual([
      'Data de abertura',
      'Chamado / técnico / fila',
      'Classificação',
      'Nota da resposta / registro',
      'Alerta de supervisão',
      'Status',
      'Temperatura',
      'Sentimento',
      'Ações',
    ]);
    await button(wrapper, 'Baixar relatório HTML').trigger('click');
    expect(files).toHaveLength(2);
    const combined = await readFile(files[1]);
    expect(combined).toContain('#22');
    expect(combined).toContain('#33');
    expect(combined).not.toContain('#11');
    await wrapper.get('dialog header button').trigger('click');
    await wrapper.get('input[value="33"]').setValue(false);
    expect(button(wrapper, 'Ver relatório (2)')).toBeUndefined();
    await button(wrapper, 'Analisar chamados (1)').trigger('click');
    await flushPromises();
    await button(wrapper, 'Baixar relatório HTML').trigger('click');
    const narrowed = await readFile(files[2]);
    expect(narrowed).toContain('#22');
    expect(narrowed).not.toContain('#33');
    wrapper.unmount();
  });
  it('keeps the consolidated download unavailable after stopping partway through the selection', async () => {
    const { wrapper, glpi } = setup();
    let finish;
    glpi.API.analyzeSentiment.mockImplementationOnce(
      () =>
        new Promise(resolve => {
          finish = resolve;
        })
    );
    await wrapper.get('input[type="checkbox"]').setValue(true);
    await button(wrapper, 'Analisar chamados (2)').trigger('click');
    await flushPromises();
    await button(wrapper, 'Parar após o chamado atual').trigger('click');
    finish({ analysis: { ticket_id: 22, status: 'no_public_text' } });
    await flushPromises();
    expect(wrapper.get('dialog').text()).toContain(
      '1 de 2 chamados processados'
    );
    expect(button(wrapper, 'Baixar relatório HTML').element.disabled).toBe(
      true
    );
    wrapper.unmount();
  });
  it.each([
    'complete',
    'missing detail',
    'missing empty detail',
    'missing ticket',
  ])(
    'reads every page and its authorized full details before a single HTML download (%s)',
    async availability => {
      const { wrapper, glpi } = setup(true);
      const files = captureDownload();
      let finishEmpty;
      await flushPromises();
      const batch = {
        id: '44',
        state: 'complete',
        total: 3,
        processed: 3,
        counts: {},
        filters: {},
      };
      glpi.API.startSentimentBatch.mockResolvedValue({ batch });
      glpi.API.get.mockImplementation(async (_account, path, params) => {
        if (path === 'sentiment/batches') return { batch };
        if (path.endsWith('/rows'))
          return {
            rows: {
              page: params.page,
              per_page: 2,
              total: availability === 'missing ticket' ? 2 : 3,
              items:
                params.page === 1
                  ? [
                      {
                        ticket_id: 11,
                        title: 'One',
                        status: 'analyzed',
                        report: {},
                      },
                      { ticket_id: 22, status: 'no_public_text' },
                    ]
                  : [{ ticket_id: 33, status: 'failed', error: 'unavailable' }],
            },
          };
        if (
          path.endsWith('/rows/11') &&
          ['complete', 'missing empty detail'].includes(availability)
        )
          return {
            analysis: {
              ticket_id: 11,
              title: 'One',
              status: 'analyzed',
              report: {
                summary: 'Texto autorizado do detalhe integral',
                risks: [],
                recommendations: [],
                evidence: [],
              },
            },
          };
        if (path.endsWith('/rows/22') && availability === 'complete') {
          return new Promise(resolve => {
            finishEmpty = resolve;
          });
        }
        return null;
      });
      await button(wrapper, 'Analisar todos do filtro (120)').trigger('click');
      await flushPromises();
      await button(wrapper, 'Baixar relatório HTML').trigger('click');
      await flushPromises();
      if (availability === 'complete') {
        expect(files).toHaveLength(0);
        expect(
          wrapper.get('[data-testid="glpi-report-export-progress"]').text()
        ).toContain('1 de 3');
        finishEmpty({
          analysis: {
            ticket_id: 22,
            status: 'no_public_text',
            ticket_metadata: { title: 'Título conferido ao exportar' },
            conversation: [],
          },
        });
        await flushPromises();
        expect(files).toHaveLength(1);
        const html = await readFile(files[0]);
        expect(html).toContain('Texto autorizado do detalhe integral');
        expect(html).toContain('Título conferido ao exportar');
        ['#11', '#22', '#33'].forEach(id => expect(html).toContain(id));
      } else if (availability !== 'missing ticket') {
        expect(files).toHaveLength(0);
        expect(wrapper.text()).toContain(
          messages.JRC_GLPI.analysis.export_failed
        );
      } else {
        expect(files).toHaveLength(0);
        expect(button(wrapper, 'Baixar relatório HTML').element.disabled).toBe(
          true
        );
        expect(wrapper.text()).toContain(
          '2 de 3 chamados do lote estão no escopo atual'
        );
      }
      wrapper.unmount();
    }
  );
});
