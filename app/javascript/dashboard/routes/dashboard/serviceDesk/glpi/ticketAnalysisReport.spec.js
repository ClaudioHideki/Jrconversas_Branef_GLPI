import { describe, it, expect } from 'vitest';
import {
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
});
