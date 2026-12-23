import {
  fullCriteriaLow,
  reviewState,
  panel,
  groupBy,
  review,
  csvCell,
  selectTickets,
  agentOptions,
  periodRange,
} from './branefMetrics';
describe('Busca gerencial da BRANEF', () => {
  const complete = {
    id: 8024,
    protocol: 'JRC-33-1110',
    agent_id: 17,
    rating: 1,
    closed_day: '2026-12-21',
    dialogueScore: 100,
    qualityScope: 'single_agent',
    fullDialogue: true,
    verifiedAgent: true,
    quality: {
      version: 'branef_dialogue_v1',
      points: 60,
      maximum: 60,
      criteria: Object.fromEntries(
        [
          'understanding',
          'courtesy',
          'clarity',
          'writing',
          'follow_through',
        ].map((name, i) => {
          const maximum = [15, 10, 10, 10, 15][i];
          return [
            name,
            {
              points: maximum,
              maximum,
              message_id: i + 1,
              observation: 'Evidência',
            },
          ];
        })
      ),
    },
  };
  it('destaca os cinco critérios sem substituir a nota original e separa o mês de encerramento', () => {
    const other = { ...complete, rating: 2, closed_day: '2027-01-01' };
    expect(fullCriteriaLow(other)).toBe(true);
    const result = panel(
      [complete, other],
      '2026-12-01',
      '2026-12-31',
      'closed_day'
    );
    expect(result.fullCriteria).toBe(1);
    expect(result.csat).toBe(0);
    expect(result.rows[0].rating).toBe(1);
    expect(reviewState(complete)).toContain('5/5');
  });
  it('não considera excelência parcial, amostra truncada, autoria incerta ou nota GLPI como prova de todos os critérios', () => {
    const variants = [
      { rating: 4 },
      { fullDialogue: false },
      { verifiedAgent: false },
      { qualityScope: 'unverified_agent' },
      { agent_id: null },
      { dialogueScore: 95 },
      { quality: null, score: 100 },
      { quality: { ...complete.quality, criteria: {} } },
      {
        quality: {
          ...complete.quality,
          criteria: {
            ...complete.quality.criteria,
            clarity: {
              maximum: 10,
              points: 10,
              message_id: null,
              observation: 'Sem prova',
            },
          },
        },
      },
    ];
    variants.forEach(change => {
      expect(fullCriteriaLow({ ...complete, ...change })).toBe(false);
    });
    expect(
      reviewState({ rating: 1, qualityScope: 'insufficient_dialogue' })
    ).toContain('insuficiente');
  });
  it('uses the complete previous calendar month at year and leap boundaries', () => {
    expect(periodRange('previous', '2026-01-01')).toEqual([
      '2025-12-01',
      '2025-12-31',
    ]);
    expect(periodRange('previous', '2024-03-10')).toEqual([
      '2024-02-01',
      '2024-02-29',
    ]);
  });
  it('counts each GLPI ticket once in totals and once per participating technician', () => {
    const rows = [
      {
        id: 1,
        technicians: ['Ana', 'Bia', 'Ana'],
        day: '2025-01-01',
        deadline: '2025-01-03',
        exceeded: true,
      },
      { id: 2, technicians: ['Ana'], day: '2026-02-03' },
    ];
    expect(
      groupBy(rows, 'technician').map(item => [item.label, item.total])
    ).toEqual([
      ['Ana', 2],
      ['Bia', 1],
    ]);
    expect(groupBy(rows, 'year').map(item => item.label)).toEqual([
      '2025',
      '2026',
    ]);
    expect(panel(rows, '', '')).toMatchObject({
      total: 2,
      withDeadline: 1,
      exceeded: 1,
    });
  });
  const tickets = [
    {
      id: 10,
      day: '2024-02-29',
      agent: 'João',
      agent_id: 12,
      technician: 'Ana',
      queue: 'N1',
      entity: 'Bahia',
      status: 5,
      protocol: 'JRC-9-10',
    },
    {
      id: 11,
      day: '2024-03-01',
      agent: 'João',
      agent_id: 17,
      technician: 'Bia',
      queue: 'N2',
      entity: 'Bahia',
      status: 2,
    },
    { id: 12, day: null, status: 1, technician: 'Ana' },
  ];
  it('keeps homonymous agents separate and distinguishes JRC agents from GLPI technicians', () => {
    expect(agentOptions(tickets).map(item => item.label)).toEqual([
      'João · #12',
      'João · #17',
    ]);
    expect(
      selectTickets(tickets, {
        agent: '12',
        technician: 'Ana',
        query: 'joao',
        status: '5',
        queue: 'N1',
        entity: 'Bahia',
      })
    ).toEqual([tickets[0]]);
    expect(selectTickets(tickets, { agent: '12', technician: 'Bia' })).toEqual(
      []
    );
    expect(selectTickets(tickets, { agent: 'none' })).toEqual([tickets[2]]);
    expect(selectTickets(tickets, { query: 'JRC-9-10' })).toEqual([tickets[0]]);
  });
  it('distinguishes customer scores, GLPI scores and rubric results from a specific dialogue', () => {
    const low = { rating: 1, score: 20, chat: 'negative', dialogueScore: 100 };
    expect(review(low)).toBe('CSAT baixo · diálogo excelente');
    expect(review({ ...low, dialogueScore: null })).toBe('Revisar nota baixa');
    expect(panel([low], '', '').csat).toBe(0);
    expect(panel([low], '', '').excellentLow).toBe(1);
    expect(panel([{ ...low, rating: 4 }], '', '').excellentLow).toBe(0);
    expect(
      panel([{ ...low, dialogueScore: null, score: 100 }], '', '').excellentLow
    ).toBe(0);
  });
  it('includes undated tickets in the entire authorized history only', () => {
    expect(panel(tickets, '', '').total).toBe(3);
    expect(panel(tickets, '2024-02-29', '2024-03-01').total).toBe(2);
    expect(
      groupBy(tickets, 'week').reduce((n, group) => n + group.total, 0)
    ).toBe(3);
    expect(periodRange('7', '2024-03-02')).toEqual([
      '2024-02-25',
      '2024-03-02',
    ]);
    expect(periodRange('all', '2024-03-02')).toEqual(['', '']);
  });
});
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
