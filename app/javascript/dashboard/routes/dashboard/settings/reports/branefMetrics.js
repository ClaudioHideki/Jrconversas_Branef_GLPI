const average = values =>
  values.length ? values.reduce((sum, x) => sum + x, 0) / values.length : null;
const rate = (count, total) => (total ? (100 * count) / total : null);
const solved = row => [5, 6].includes(row.status);
export const low = row => [1, 2].includes(row.rating);
export function review(row) {
  if (!row.rating) return 'Sem resposta';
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
export function panel(input, from, to) {
  const rows = input.filter(row => row.day && row.day >= from && row.day <= to);
  const previous = input.filter(
    row => row.day && row.day < from && !solved(row)
  ).length;
  const done = rows.filter(solved);
  const samples = done.filter(x => typeof x.on_time === 'boolean');
  const answered = rows.filter(x => x.rating >= 1 && x.rating <= 5);
  const pending = rows.filter(x => x.status === 4).length;
  return {
    rows,
    previous,
    total: rows.length,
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
    divergent: answered.filter(x => review(x) === 'Divergência').length,
  };
}
function monday(day) {
  const date = new Date(day + 'T00:00:00Z');
  date.setUTCDate(date.getUTCDate() - ((date.getUTCDay() + 6) % 7));
  return date.toISOString().slice(0, 10);
}
export function groupBy(rows, key) {
  const groups = new Map();
  rows.forEach(row => {
    let label = row[key] || 'Não identificado';
    if (key === 'week') label = monday(row.day);
    if (key === 'month') label = row.day.slice(0, 7);
    if (!groups.has(label)) groups.set(label, []);
    groups.get(label).push(row);
  });
  return Array.from(groups, ([label, items]) => ({
    label,
    ...panel(items, '', '9999-12-31'),
  })).sort((a, b) =>
    ['week', 'month', 'day'].includes(key)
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
