import { describe, it, expect } from 'vitest';
import { JSDOM } from 'jsdom';
import {
  analysisReportColumns,
  analysisReportCells,
  analysisReportHtml,
  analysisReportCsv,
  responseScore,
  summarizeTechnicians,
} from './ticketAnalysisReport';
const row = {
  ticket_id: 12,
  title: '<img src=x onerror=alert(1)>',
  status: 'analyzed',
  model: 'account-model',
  analyzed_at: '2026-11-24',
  usage: { input_tokens: 10, output_tokens: 5, total_tokens: 15 },
  source_window: {
    analyzed_records: 2,
    omitted_records: 0,
    truncated_records: 1,
  },
  assignment: { technician_ids: [21], group_ids: [3] },
  author_records: [
    {
      id: 'ITILFollowup/42',
      author_id: 22,
      role: 'operator',
      writing_review: true,
    },
  ],
  report: {
    summary: '=SUM(1)',
    customer_sentiment: 'neutral',
    agent_sentiment: 'insufficient_data',
    quality_score: null,
    risks: [],
    recommendations: [],
    evidence: [
      { message_id: 'Ticket/12', observation: '<script>bad()</script>' },
    ],
    limitations: 'Texto reduzido',
  },
};
describe('human-readable per-ticket reports', () => {
  it('shows verified author names with their source IDs separately from the assigned technician', () => {
    const author = {
      ...row.author_records[0],
      author_name: 'Pessoa de teste <b>literal</b>',
    };
    const selected = {
      ...row,
      author_records: [author],
      conversation: [{ ...author, content: 'Resposta de teste' }],
      ticket_metadata: { technician: 'Outra pessoa atribuída' },
    };
    const cell = analysisReportCells(selected)[1];
    expect(cell).toContain('Outra pessoa atribuída');
    expect(cell).toContain('Pessoa de teste <b>literal</b> · Autor GLPI #22');
    expect(summarizeTechnicians([selected])[0].author).toContain(
      'Pessoa de teste'
    );
    const view = new JSDOM(analysisReportHtml([selected]), {
      runScripts: 'dangerously',
    });
    const doc = view.window.document;
    const dialog = doc.querySelector('dialog');
    dialog.showModal = () => dialog.setAttribute('open', '');
    doc.querySelector('button[data-detail]').click();
    expect(dialog.querySelector('#panel-conversation').textContent).toContain(
      'Pessoa de teste <b>literal</b> · Autor GLPI #22'
    );
    expect(dialog.querySelector('b')).toBeNull();
    expect(doc.querySelectorAll('tr[data-ticket]')).toHaveLength(1);
    view.window.close();
  });
  it('limits the technician and queue totals to all filtered tickets and distinguishes missing alert evidence', () => {
    const first = {
      ...row,
      title: 'Primeiro',
      quality_rubric: {
        criteria: {
          courtesy: { points: 6, maximum: 10, message_id: 'ITILFollowup/42' },
        },
      },
    };
    const unknown = {
      ...row,
      title: 'Segundo',
      ticket_id: 22,
      report: { customer_sentiment: 'neutral' },
    };
    const third = {
      ...row,
      title: 'Terceiro',
      ticket_id: 32,
      assignment: { group_ids: [7] },
      report: { ...row.report, risks: ['Revisar'] },
    };
    const view = new JSDOM(analysisReportHtml([first, unknown, third]), {
      runScripts: 'dangerously',
    });
    const doc = view.window.document;
    const search = doc.querySelector('input[type=search]');
    const visibleTotals = () =>
      [
        ...doc.querySelectorAll(
          '[data-rollup]:not([hidden]) tbody tr:not([hidden])'
        ),
      ].map(tr => [...tr.cells].map(td => td.textContent));
    expect(visibleTotals()).toHaveLength(2);
    search.value = 'Segundo';
    search.dispatchEvent(new view.window.Event('input'));
    expect(visibleTotals()).toEqual([
      [
        'Fila #3',
        'Autor GLPI #22',
        '1',
        '0',
        'Não foi possível avaliar',
        'Não foi possível avaliar',
        'Não apurado',
      ],
    ]);
    search.value = 'Primeiro';
    search.dispatchEvent(new view.window.Event('input'));
    expect(visibleTotals()[0].slice(2)).toEqual([
      '1',
      '0',
      '6.0/10 (1)',
      'Não foi possível avaliar',
      '0',
    ]);
    search.value = 'Inexistente';
    search.dispatchEvent(new view.window.Event('input'));
    expect(visibleTotals()).toHaveLength(0);
    view.window.close();
  });
  it('provides the same eight columns to the popup and standalone report', () => {
    expect(analysisReportColumns).toEqual([
      'Data de abertura',
      'Chamado / técnico / fila',
      'Classificação',
      'Nota da resposta / registro',
      'Alerta de supervisão',
      'Status',
      'Temperatura',
      'Sentimento',
    ]);
    const cells = analysisReportCells(row);
    expect(cells).toHaveLength(8);
    expect(cells[1]).toContain('#12');
    expect(cells[1]).toContain('#21');
    expect(cells[1]).toContain('#3');
    expect(cells[7]).toContain('Neutro');
    expect(cells[6]).not.toMatch(/frio|quente/i);
  });

  it('opens only selected tickets, switches detail tabs, and filters by observed month', () => {
    const november = {
      ...row,
      ticket_metadata: { date: '2026-11-05 10:00:00', status: 2 },
      conversation: [
        {
          ...row.author_records[0],
          occurred_at: '2026-11-05T10:05:00-03:00',
          content: 'Resposta pública <b>literal</b>',
        },
      ],
    };
    const december = {
      ticket_id: 30,
      ticket_metadata: { date: '2026-12-03 08:00:00' },
      title: 'Outro chamado',
      status: 'no_public_text',
    };
    const html = analysisReportHtml([november, december], '2026-12-15');
    const view = new JSDOM(html, { runScripts: 'dangerously' });
    const doc = view.window.document;
    const click = (selector, root = doc) =>
      root.querySelector(selector).click();
    const tickets = () =>
      [...doc.querySelectorAll('tr[data-ticket]')].filter(item => !item.hidden);
    expect(tickets()).toHaveLength(2);
    expect(doc.querySelector('button[data-month="2026-10"]')).toBeNull();
    click('button[data-month="2026-11"]');
    expect(tickets()).toHaveLength(1);
    expect(tickets()[0].textContent).toContain('#12');
    const dialog = doc.querySelector('dialog');
    dialog.showModal = () => dialog.setAttribute('open', '');
    click('[data-detail]', tickets()[0]);
    expect(dialog.open).toBe(true);
    expect(dialog.querySelector('h2').textContent).toContain('#12');
    click('button[data-section="conversation"]', dialog);
    const conversation = dialog.querySelector(
      '[role="tabpanel"]:not([hidden])'
    );
    expect(conversation.textContent).toContain('ITILFollowup/42');
    expect(conversation.textContent).toContain(
      'Resposta pública <b>literal</b>'
    );
    expect(conversation.querySelector('b')).toBeNull();
    const input = doc.querySelector('input[type="search"]');
    input.value = 'Outro chamado';
    input.dispatchEvent(new view.window.Event('input'));
    expect(tickets()).toHaveLength(0);
    view.window.close();
  });

  it('shows legacy evidence and incomplete states without creating points or transcript', () => {
    const html = analysisReportHtml([
      {
        ...row,
        quality_rubric: null,
        report: { ...row.report, quality_score: 71 },
      },
    ]);
    const doc = new DOMParser().parseFromString(html, 'text/html');
    expect(doc.querySelector('tr[data-ticket]').textContent).toContain(
      '71/100'
    );
    expect(doc.querySelector('tr[data-ticket]').textContent).not.toContain(
      '/60'
    );
    expect(doc.body.textContent).toContain('Consolidado por técnico e fila');
    expect(html).toContain('Texto público indisponível nesta análise');
    expect(html).not.toContain('undefined');
    expect(doc.querySelectorAll('script')).toHaveLength(1);
    expect(doc.querySelector('script').nonce).toBeTruthy();
    expect(doc.querySelector('script').textContent).not.toContain(row.title);
    expect(doc.querySelector('meta[http-equiv]').content).toContain(
      "default-src 'none'"
    );
  });

  it('counts unique tickets per responding author and credits only the cited criterion', () => {
    const other = { id: 'ITILSolution/51', author_id: 23, role: 'operator' };
    const item = {
      ...row,
      author_records: [...row.author_records, ...row.author_records, other],
      supervision_alert: true,
      quality_rubric: {
        score: null,
        criteria: {
          courtesy: { points: 10, maximum: 10, message_id: 'ITILFollowup/42' },
          writing: { points: 5, maximum: 10, message_id: other.id },
        },
      },
    };
    const result = summarizeTechnicians([item]);
    expect(result).toHaveLength(2);
    expect(result[0]).toMatchObject({
      author: 'Autor GLPI #22',
      responded: 1,
      alerts: 1,
      courtesyPoints: 10,
      writingCount: 0,
    });
    expect(result[1]).toMatchObject({
      author: 'Autor GLPI #23',
      responded: 1,
      alerts: 1,
      writingPoints: 5,
      courtesyCount: 0,
    });
    expect(
      responseScore({ ...item, report: { quality_score: 98 } })
    ).toBeNull();
    expect(
      analysisReportHtml([item], '2026-11-24', { id: 1, total: 1, filters: {} })
    ).toContain('Consolidado por técnico e fila');
  });

  it('counts SLA and rubric only when the source supports them, independent of temperature and satisfaction', () => {
    const current = {
      ...row,
      ticket_metadata: {
        status: 5,
        date: '2026-10-05 10:00:00',
        date_mod: '2026-11-05 10:00:00',
        time_to_resolve: '2026-10-08 10:00:00',
        solvedate: '2026-10-08 09:55:00',
        group: 'Equipe de teste',
        technician: 'Técnico atribuído de teste',
      },
      quality_rubric: {
        points: 45,
        maximum: 60,
        score: 75,
        classification: 'regular',
        criteria: {
          courtesy: {
            points: 7.5,
            maximum: 10,
            message_id: 'ITILFollowup/42',
            observation: 'Explicou os prazos.',
          },
        },
      },
      report: {
        ...row.report,
        customer_sentiment: 'negative',
        risks: ['Prazo pendente de confirmação'],
      },
      private_note: 'material fora da projeção',
    };
    const other = { ...row, ticket_id: 21 };
    const cells = analysisReportCells(current);
    expect(cells[1]).toContain(current.ticket_metadata.technician);
    expect(cells[2]).toBe('Regular');
    expect(cells[3]).toContain('45/60');
    expect(cells[4]).toContain('Com alerta');
    expect(cells[5]).toContain('Resolvido no prazo');
    expect(cells[6]).toBe('Não foi possível avaliar');
    const html = analysisReportHtml([current, other]);
    expect(html).toContain('Explicou os prazos.');
    expect(html).not.toContain(current.private_note);
    const view = new JSDOM(html, { runScripts: 'dangerously' });
    const doc = view.window.document;
    expect(doc.querySelector('[data-count=within]').textContent).toBe('1');
    expect(doc.querySelector('[data-count=reviewed]').textContent).toBe('1');
    const basis = doc.querySelector('#basis');
    basis.value = 'rubric';
    basis.dispatchEvent(new view.window.Event('change'));
    expect(doc.querySelector('[data-count=matched]').textContent).toBe('1');
    basis.value = '';
    basis.dispatchEvent(new view.window.Event('change'));
    doc.querySelector('[data-month="2026-11"]').click();
    expect(doc.querySelector('[data-count=matched]').textContent).toBe('1');
    doc.querySelector('#scope').value = 'opened';
    doc.querySelector('#scope').dispatchEvent(new view.window.Event('change'));
    expect(doc.querySelector('[data-count=matched]').textContent).toBe('0');
    expect(doc.querySelector('[data-count=within]').textContent).toBe('—');
    view.window.close();
  });

  it('groups a responding author by native group IDs even when only one ticket has the display name', () => {
    const summaries = summarizeTechnicians([
      row,
      { ...row, ticket_id: 19, ticket_metadata: { group: 'Grupo confirmado' } },
    ]);
    expect(summaries).toHaveLength(1);
    expect(summaries[0]).toMatchObject({
      responded: 2,
      queue: 'Grupo confirmado',
    });
  });

  it('limits monthly tabs to the chosen historical window while preserving earlier openings in the overview', () => {
    const selected = {
      ...row,
      ticket_metadata: {
        date: '2024-01-10 12:20:00',
        date_mod: '2026-12-02 16:22:00',
      },
      conversation: [
        {
          id: 'ITILFollowup/42',
          role: 'operator',
          occurred_at: '2026-11-12T11:15:00-03:00',
          content: 'Trecho público.',
        },
      ],
    };
    const html = analysisReportHtml([selected], '2026-12-03', {
      id: 2,
      total: 1,
      filters: { from: '2026-10-01', to: '2026-12-01' },
    });
    const doc = new DOMParser().parseFromString(html, 'text/html');
    expect(
      [...doc.querySelectorAll('button[data-month]')].map(
        button => button.dataset.month
      )
    ).toEqual(['', '2026-11']);
    expect(doc.querySelector('tr[data-ticket]').textContent).toContain('#12');
  });

  it('preserves ticket numbers, real receipts and coverage while escaping untrusted HTML', () => {
    const html = analysisReportHtml(
      [row, { ticket_id: 3, status: 'no_public_text' }],
      '2026-11-24'
    );
    expect(html.indexOf('Chamado #3')).toBeLessThan(
      html.indexOf('Chamado #12')
    );
    expect(html).toContain('total: 15');
    expect(html).toContain('1 reduzidos');
    expect(html).toContain('Ticket/12');
    expect(html).toContain('Técnicos atribuídos</dt><dd>21');
    expect(html).toContain('Grupos atribuídos</dt><dd>3');
    expect(html).toContain('ITILFollowup/42 · Autor GLPI #22');
    expect(html).toContain('Revisar pontuação ou espaçamento');
    expect(html).not.toContain('<script>');
    expect(html).not.toContain('<img');
    expect(html).toContain('&lt;script&gt;');
  });
  it('exports one row per actual result and neutralizes spreadsheet formulas', () => {
    const csv = analysisReportCsv([
      row,
      { ticket_id: 4, status: 'failed', error: 'provider_unavailable' },
    ]);
    expect(csv).toContain('provider_unavailable');
    expect(csv).toContain("'=SUM(1)");
    expect(csv).toContain('15');
    expect(csv.split('\r\n')).toHaveLength(3);
    expect(csv).not.toContain('estimado');
  });

  it('keeps every chosen ticket across report pages and allows keyboard navigation between months', () => {
    const rows = Array.from({ length: 37 }, (_, index) => ({
      ticket_id: index + 1,
      status: 'no_public_text',
      ticket_metadata: {
        date: index < 35 ? '2026-08-01 08:00:00' : '2026-09-02 10:00:00',
      },
    }));
    const view = new JSDOM(analysisReportHtml(rows), {
      runScripts: 'dangerously',
    });
    const doc = view.window.document;
    expect(doc.querySelectorAll('tr[data-ticket]')).toHaveLength(37);
    expect(doc.querySelectorAll('tr[data-ticket]:not([hidden])')).toHaveLength(
      35
    );
    doc.querySelector('#next').click();
    expect(doc.querySelectorAll('tr[data-ticket]:not([hidden])')).toHaveLength(
      2
    );
    doc
      .querySelector('[data-month=""]')
      .dispatchEvent(
        new view.window.KeyboardEvent('keydown', { key: 'End', bubbles: true })
      );
    expect(
      doc.querySelector('[data-month="2026-09"]').getAttribute('aria-selected')
    ).toBe('true');
    expect(doc.querySelector('#pager').hidden).toBe(true);
    view.window.close();
  });
});
