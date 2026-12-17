import { panel, groupBy, review, csvCell } from './branefMetrics';
describe('Branef GLPI operations', () => {
  const rows = [
    { id: 1, day: '2026-11-25', status: 2 },
    {
      id: 2,
      day: '2026-12-01',
      status: 5,
      days: 2,
      rating: 1,
      score: 90,
      on_time: true,
    },
    {
      id: 3,
      day: '2026-12-02',
      status: 6,
      days: 0,
      rating: 5,
      score: 40,
      on_time: false,
    },
    { id: 4, day: '2026-12-02', status: 4, rating: 3 },
    { id: 5, day: '2026-12-02', status: 2 },
    { id: 6, day: '2026-12-03', status: 5 },
    { id: 7, day: '2026-12-04', status: 2 },
  ];
  it('uses only tickets opened in the period for resolution, excluding carried backlog', () => {
    const data = panel(rows, '2026-12-01', '2026-12-03');
    expect(data).toMatchObject({
      total: 5,
      solved: 3,
      ongoing: 1,
      pending: 1,
      previous: 1,
      rate: 60,
      days: 1,
      sla: 50,
      measured: 2,
      low: 1,
      csat: 100 / 3,
    });
    expect(groupBy(data.rows, 'week')).toHaveLength(1);
    expect(groupBy(data.rows, 'day')).toHaveLength(3);
    expect(panel([], '', '')).toMatchObject({
      rate: null,
      csat: null,
      sla: null,
      days: null,
    });
  });
  it('keeps the survey unchanged and flags both directions for review', () => {
    expect(review(rows[1])).toBe('Divergência');
    expect(rows[1].rating).toBe(1);
    expect(review(rows[2])).toBe('Divergência');
    expect(review({ rating: 1, score: null })).toBe('Revisar nota baixa');
    expect(review({ rating: null, score: 0 })).toBe('Sem resposta');
    expect(csvCell('  =123')).toBe('"\'  =123"');
  });
});

it('shows readable GLPI paths and polls without submitting another inference', async () => {
  const { sourcePath, awaitReview } = await import('./branefMetrics');
  expect(sourcePath('A &gt; B &amp; C')).toBe('A › B & C');
  const calls = [];
  const result = await awaitReview(
    async poll => {
      calls.push(poll);
      return { data: poll ? { review: { count: 2 } } : { state: 'pending' } };
    },
    async () => {}
  );
  expect(calls).toEqual([false, true]);
  expect(result.count).toBe(2);
  await expect(
    awaitReview(async () => ({ data: { state: 'failed' } }))
  ).rejects.toThrow();
});
