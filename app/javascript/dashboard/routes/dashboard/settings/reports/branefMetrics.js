const average = values =>
  values.length ? values.reduce((sum, x) => sum + x, 0) / values.length : null;
const rate = (count, total) => (total ? (100 * count) / total : null);
const solved = row => [5, 6].includes(row.status);
export const normalizeReportText = value =>
  String(value ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .trim();

// Older snapshots can contain a display name without an account membership id.
const agentKey = row => {
  if (row.agent_id != null) return String(row.agent_id);
  return row.agent ? 'name:' + row.agent : 'none';
};
export function agentOptions(rows) {
  const agents = new Map();
  const counts = new Map();
  rows.forEach(row => {
    const key = agentKey(row);
    if (key === 'none' || agents.has(key)) return;
    const name = row.agent || 'Agente';
    agents.set(key, name);
    counts.set(name, (counts.get(name) || 0) + 1);
  });
  return Array.from(agents, ([key, name]) => ({
    key,
    label:
      counts.get(name) > 1 && !key.startsWith('name:')
        ? name + ' · #' + key
        : name,
  })).sort((a, b) =>
    a.label.localeCompare(b.label, 'pt-BR', { numeric: true })
  );
}
export function selectTickets(rows, filters) {
  const q = normalizeReportText(filters.query);
  return rows.filter(row => {
    if (filters.agent && agentKey(row) !== filters.agent) return false;
    if (filters.status && String(row.status) !== filters.status) return false;
    if (filters.priority && String(row.priority) !== filters.priority)
      return false;
    if (filters.type && String(row.type) !== filters.type) return false;
    if (filters.link && (filters.link === 'yes') !== Boolean(row.protocol))
      return false;
    if (
      filters.technician &&
      !(row.technicians || [row.technician]).includes(filters.technician)
    )
      return false;
    if (filters.queue && row.queue !== filters.queue) return false;
    if (filters.entity && row.entity !== filters.entity) return false;
    if (filters.category && row.category !== filters.category) return false;
    if (!q) return true;
    if (/^#\d+$/.test(q)) return String(row.id) === q.slice(1);
    return normalizeReportText(
      [
        '#' + row.id,
        row.title,
        row.agent,
        row.technician,
        row.protocol,
        row.queue,
        row.category,
        row.entity,
        row.profile,
      ].join(' ')
    ).includes(q);
  });
}
export function periodRange(key, today) {
  if (key === 'all') return ['', ''];
  if (key === 'month') return [today.slice(0, 8) + '01', today];
  if (key === 'previous') {
    const end = new Date(today.slice(0, 8) + '01T00:00:00Z');
    end.setUTCDate(0);
    const day = end.toISOString().slice(0, 10);
    return [day.slice(0, 8) + '01', day];
  }
  const start = new Date(today + 'T00:00:00Z');
  start.setUTCDate(start.getUTCDate() - Number(key) + 1);
  return [start.toISOString().slice(0, 10), today];
}
export const low = row => [1, 2].includes(row.rating);
// A high weighted score alone does not establish full marks in every criterion.
const weights = {
  understanding: 15,
  courtesy: 10,
  clarity: 10,
  writing: 10,
  follow_through: 15,
};
export function fullCriteriaLow(row) {
  const q = row.quality;
  return Boolean(
    low(row) &&
      row.protocol &&
      row.agent_id &&
      row.closed_day &&
      row.verifiedAgent === true &&
      !row.agent_conflict &&
      row.fullDialogue === true &&
      row.qualityScope === 'single_agent' &&
      row.dialogueScore === 100 &&
      q?.version === 'branef_dialogue_v1' &&
      q.maximum === 60 &&
      q.points === 60 &&
      Object.entries(weights).every(([key, max]) => {
        const item = q.criteria?.[key];
        return (
          item?.maximum === max &&
          item.points === max &&
          Number.isInteger(item.message_id) &&
          item.message_id > 0 &&
          !!item.observation?.trim()
        );
      })
  );
}
export function reviewState(row) {
  if (!low(row)) return '';
  if (row.agent_conflict) return 'Conferir autoria da pesquisa';
  if (row.qualityScope === 'insufficient_dialogue')
    return 'Diálogo insuficiente';
  if (row.qualityScope === 'disabled') return 'Avaliação desativada';
  if (row.qualityScope === 'unverified_agent') return 'Autoria não confirmada';
  if (row.fullDialogue === false) return 'Amostra parcial';
  if (fullCriteriaLow(row))
    return '5/5 critérios atendidos · revisar com o gestor';
  if (!row.evidence) return 'Aguardando revisão';
  return Number.isFinite(row.dialogueScore)
    ? 'Conferir critérios'
    : 'Avaliação incompleta';
}
export const excellentLow = row =>
  low(row) && Number.isFinite(row.dialogueScore) && row.dialogueScore >= 90;
export function review(row) {
  if (!row.rating) return 'Sem resposta';
  if (excellentLow(row)) return 'CSAT baixo · diálogo excelente';
  if (Number.isFinite(row.dialogueScore)) {
    if (
      (low(row) && row.dialogueScore >= 80) ||
      (row.rating >= 4 && row.dialogueScore < 60)
    )
      return 'Divergência';
    return low(row) ? 'Revisar nota baixa' : 'Sem alerta';
  }
  if (
    (low(row) && row.chat === 'positive') ||
    (row.rating >= 4 && row.chat === 'negative')
  )
    return 'Divergência';
  if (
    Number.isFinite(row.score) &&
    ((low(row) && row.score >= 80) || (row.rating >= 4 && row.score < 60))
  )
    return 'Divergência';
  if (low(row)) return 'Revisar nota baixa';
  return Number.isFinite(row.score) ? 'Sem alerta' : 'Sem nota NICO';
}
export const divergent = row =>
  excellentLow(row) || review(row) === 'Divergência';
export function panel(input, from, to, dateField = 'day') {
  const rows =
    !from && !to
      ? input
      : input.filter(
          row =>
            row[dateField] && row[dateField] >= from && row[dateField] <= to
        );
  const previous = input.filter(
    row => dateField === 'day' && row.day && row.day < from && !solved(row)
  ).length;
  const done = rows.filter(solved);
  const samples = done.filter(x => typeof x.on_time === 'boolean');
  const answered = rows.filter(x => x.rating >= 1 && x.rating <= 5);
  const pending = rows.filter(x => x.status === 4).length;
  return {
    rows,
    previous,
    total: rows.length,
    withDeadline: rows.filter(row => !!row.deadline).length,
    exceeded: rows.filter(row => row.deadline && row.exceeded === true).length,
    linked: rows.filter(row => !!row.protocol).length,
    solved: done.length,
    pending,
    ongoing: rows.filter(x => [2, 3].includes(x.status)).length,
    fresh: rows.filter(x => x.status === 1).length,
    rate: rate(done.length, rows.length),
    days: average(done.map(x => x.days).filter(Number.isFinite)),
    minutes: average(rows.map(x => x.minutes).filter(Number.isFinite)),
    sla: rate(samples.filter(x => x.on_time).length, samples.length),
    measured: samples.length,
    answers: answered.length,
    low: answered.filter(low).length,
    csat: rate(answered.filter(x => x.rating >= 4).length, answered.length),
    score: average(rows.map(x => x.score).filter(Number.isFinite)),
    divergent: answered.filter(divergent).length,
    excellentLow: answered.filter(excellentLow).length,
    fullCriteria: answered.filter(fullCriteriaLow).length,
    insufficient: answered.filter(
      row => row.qualityScope === 'insufficient_dialogue'
    ).length,
    dialogueScore: average(
      answered.map(row => row.dialogueScore).filter(Number.isFinite)
    ),
    reviewed: answered.filter(row => Number.isFinite(row.dialogueScore)).length,
  };
}
function monday(day) {
  const date = new Date(day + 'T00:00:00Z');
  date.setUTCDate(date.getUTCDate() - ((date.getUTCDay() + 6) % 7));
  return date.toISOString().slice(0, 10);
}
export function groupBy(rows, key, dateField = 'day') {
  const groups = new Map();
  rows.forEach(row => {
    const day = row[dateField];
    let label = (key === 'day' ? day : row[key]) || 'Não identificado';
    if (day && key === 'week') label = monday(day);
    if (day && key === 'month') label = day.slice(0, 7);
    if (day && key === 'year') label = day.slice(0, 4);
    const keys =
      key === 'technician' && row.technicians?.length
        ? row.technicians
        : [label];
    new Set(keys).forEach(name => {
      if (!groups.has(name)) groups.set(name, []);
      groups.get(name).push(row);
    });
  });
  return Array.from(groups, ([label, items]) => ({
    label,
    ...panel(items, '', ''),
  })).sort((a, b) =>
    ['week', 'month', 'day', 'year'].includes(key)
      ? String(a.label).localeCompare(String(b.label))
      : b.total - a.total
  );
}
export function csvCell(value) {
  const text = String(value ?? '').replace(/"/g, '""');
  return '"' + (/^\s*[=+@-]/.test(text) ? "'" : '') + text + '"';
}

export function sourcePath(value) {
  return value?.replace(/(?:&gt;|>)/gi, '›').replace(/&amp;/gi, '&');
}

export async function awaitReview(request, wait) {
  const { data } = await request(false);
  if (data.review) return data.review;
  if (data.state !== 'pending') throw new Error('review_failed');
  for (let i = 0; i < 50; i += 1) {
    // Poll the same scoped result. Only the initial call may enqueue an analysis.
    // eslint-disable-next-line no-await-in-loop
    await wait();
    // eslint-disable-next-line no-await-in-loop
    const { data: next } = await request(true);
    if (next.review) return next.review;
    if (next.state !== 'pending') throw new Error('review_failed');
  }
  throw new Error('review_timeout');
}
