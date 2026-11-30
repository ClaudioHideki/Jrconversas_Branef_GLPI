import { zonedTimeToUtc } from 'date-fns-tz';
import { formatGlpiDate } from './presentation';
import reportStyle from './ticketAnalysisReport.css?raw';
import reportControls from './ticketAnalysisReportControls.js?raw';

const escape = value =>
  String(value ?? '').replace(
    /[&<>"']/g,
    ch =>
      ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[
        ch
      ]
  );
const labels = {
  positive: 'Positivo',
  neutral: 'Neutro',
  negative: 'Negativo',
  mixed: 'Misto',
  insufficient_data: 'Evidência insuficiente',
};
const label = value => labels[value] || 'Evidência insuficiente';
const authorRoles = {
  customer: 'Solicitante',
  operator: 'Atendente identificado',
  unknown: 'Papel não confirmado',
};

export const criterionLabels = {
  understanding: 'Entendimento do pedido',
  courtesy: 'Cordialidade',
  clarity: 'Linguagem clara',
  writing: 'Escrita correta',
  follow_through: 'Retorno e condução',
};
export const classificationLabels = {
  excellent: 'Excelente',
  good: 'Bom',
  regular: 'Regular',
  poor: 'Ruim',
  terrible: 'Péssimo',
};
export const responseScore = row =>
  row.quality_rubric ? row.quality_rubric.score : row.report?.quality_score;

export const analysisReportColumns = [
  'Data de abertura',
  'Chamado / técnico / fila',
  'Classificação',
  'Nota da resposta / registro',
  'Alerta de supervisão',
  'Status',
  'Temperatura',
  'Sentimento',
];

const unavailable = 'Não informado';
const unassessed = 'Não foi possível avaliar';
const states = [
  'Novo',
  'Em atendimento · atribuído',
  'Em atendimento · planejado',
  'Pendente',
  'Solucionado',
  'Fechado',
];
const priorities = [
  'Muito baixa',
  'Baixa',
  'Média',
  'Alta',
  'Muito alta',
  'Crítica',
];
const outcomes = {
  analyzed: 'Análise concluída',
  no_public_text: 'Sem texto público',
  failed: 'Falha na análise',
  queued: 'Na fila',
  running: 'Em análise',
  cancelled: 'Análise cancelada',
};

function assignmentText(row, field) {
  const technician = field === 'technician';
  const name = row.ticket_metadata?.[field];
  if (typeof name === 'string' && name.trim()) return name;
  const ids = row.assignment?.[technician ? 'technician_ids' : 'group_ids'];
  if (!Array.isArray(ids))
    return technician ? 'Técnico não identificado' : 'Fila não identificada';
  return (
    [...new Set(ids)]
      .sort((a, b) => a - b)
      .map(id => (technician ? 'Técnico #' : 'Fila #') + id)
      .join(' / ') ||
    (technician ? 'Sem técnico atribuído' : 'Sem fila atribuída')
  );
}

const nativeDate = value =>
  /^\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d$/.test(value) &&
  !value.startsWith('0000');

function solutionSla(row) {
  const {
    status,
    time_to_resolve: due,
    solvedate: solved,
  } = row.ticket_metadata || {};
  if (
    !row.ticket_metadata ||
    !Object.hasOwn(row.ticket_metadata, 'time_to_resolve')
  )
    return 'Prazo indisponível nesta análise';
  if (!nativeDate(due)) return 'Sem prazo registrado';
  if (!states[Number(status) - 1]) return 'Situação do prazo indisponível';
  if ([5, 6].includes(Number(status))) {
    if (!nativeDate(solved)) return 'Data de solução indisponível';
    return solved.replace('T', ' ') <= due.replace('T', ' ')
      ? 'Resolvido no prazo'
      : 'Resolvido após o prazo';
  }
  if (!row.analyzed_at || !row.period?.timezone)
    return 'Situação do prazo indisponível';
  const deadline = zonedTimeToUtc(due, row.period.timezone).getTime();
  const cutoff = Date.parse(row.analyzed_at);
  if (!Number.isFinite(deadline) || !Number.isFinite(cutoff))
    return 'Situação do prazo indisponível';
  return deadline < cutoff
    ? 'Em aberto com prazo vencido'
    : 'Em aberto · prazo vigente';
}

function supervisionFlag(row) {
  return (
    row.supervision_alert ??
    (Array.isArray(row.report?.risks) ? Boolean(row.report.risks.length) : null)
  );
}

function supervision(row) {
  const alert = supervisionFlag(row);
  if (alert == null) return 'Não apurado';
  return alert ? 'Com alerta de supervisão' : 'Sem alerta no recorte';
}

function authorText(id, name) {
  if (!id) return 'Autor não identificado';
  const reference = 'Autor GLPI #' + id;
  return typeof name === 'string' && name.trim()
    ? name.trim() + ' · ' + reference
    : reference;
}

function respondingAuthors(row) {
  const authors = new Map();
  (row.author_records || []).forEach(record => {
    if (
      record.role !== 'operator' ||
      !record.author_id ||
      !/^ITIL(?:Followup|Solution)\//.test(record.id)
    )
      return;
    const id = String(record.author_id);
    const records = authors.get(id) || [];
    records.push(record);
    authors.set(id, records);
  });
  return authors;
}

const confirmedNames = records =>
  new Set(records.map(record => record.author_name?.trim()).filter(Boolean));

export function analysisReportCells(row) {
  const meta = row.ticket_metadata || {};
  const classification =
    classificationLabels[row.quality_rubric?.classification];
  const score = responseScore(row);
  const points = row.quality_rubric?.points;
  const title = meta.title || row.title;
  const status = states[Number(meta.status) - 1] || unavailable;
  const priority = priorities[Number(meta.priority) - 1];
  const responders = [...respondingAuthors(row)].map(([id, records]) => {
    const names = confirmedNames(records);
    return authorText(id, names.size === 1 ? [...names][0] : null);
  });
  return [
    meta.date ? formatGlpiDate(meta.date, row.period?.timezone) : unavailable,
    [
      `#${row.ticket_id}${title ? ' · ' + title : ''}`,
      'Atribuição · ' + assignmentText(row, 'technician'),
      'Fila · ' + assignmentText(row, 'group'),
      responders.length ? 'Resposta · ' + responders.join(', ') : null,
    ]
      .filter(Boolean)
      .join('\n'),
    classification ||
      (row.status === 'analyzed'
        ? unassessed
        : outcomes[row.status] || unavailable),
    score == null
      ? unassessed
      : [
          score + '/100',
          points == null
            ? 'Avaliação anterior'
            : points + '/' + row.quality_rubric.maximum + ' pontos',
        ].join('\n'),
    supervision(row),
    [
      status,
      priority && 'Prioridade ' + priority.toLowerCase(),
      meta.status && solutionSla(row),
    ]
      .filter(Boolean)
      .join('\n'),
    unassessed,
    row.report
      ? 'Cliente · ' +
        label(row.report.customer_sentiment) +
        '\nAtendente · ' +
        label(row.report.agent_sentiment)
      : unassessed,
  ];
}

export function summarizeTechnicians(entries) {
  const groups = new Map();
  entries
    .filter(row => row.status === 'analyzed')
    .forEach(row => {
      const queue = assignmentText(row, 'group');
      const ids = row.assignment?.group_ids;
      const queueId = Array.isArray(ids)
        ? [...new Set(ids.map(String))].sort()
        : queue;
      const byAuthor = respondingAuthors(row);
      if (!byAuthor.size) byAuthor.set(null, []);
      byAuthor.forEach((records, authorId) => {
        const key = JSON.stringify([queueId, authorId]);
        const item = groups.get(key) || {
          key,
          queue,
          authorId,
          authorNames: new Set(),
          responded: 0,
          unidentified: 0,
          courtesyPoints: 0,
          courtesyCount: 0,
          writingPoints: 0,
          writingCount: 0,
          alerts: 0,
          unknownAlerts: 0,
        };
        if (row.ticket_metadata?.group) item.queue = queue;
        confirmedNames(records).forEach(name => item.authorNames.add(name));
        if (authorId) item.responded += 1;
        else item.unidentified += 1;
        const criteria = row.quality_rubric?.criteria;
        ['courtesy', 'writing'].forEach(criterion => {
          const assessment = criteria?.[criterion];
          if (
            assessment?.points != null &&
            records.some(record => record.id === assessment.message_id)
          ) {
            item[criterion + 'Points'] += assessment.points;
            item[criterion + 'Count'] += 1;
          }
        });
        const flag = supervisionFlag(row);
        if (flag == null) item.unknownAlerts += 1;
        else if (flag) item.alerts += 1;
        groups.set(key, item);
      });
    });
  return [...groups.values()]
    .map(item => {
      const { alerts, unknownAlerts, responded, unidentified } = item;
      let alertSummary = String(alerts);
      if (unknownAlerts === responded + unidentified)
        alertSummary = 'Não apurado';
      else if (unknownAlerts)
        alertSummary += ' · ' + unknownAlerts + ' sem avaliação';
      const { authorId, authorNames, ...summary } = item;
      const author = authorText(
        authorId,
        authorNames.size === 1 ? [...authorNames][0] : null
      );
      return { ...summary, author, alertSummary };
    })
    .sort(
      (a, b) => a.queue.localeCompare(b.queue) || b.responded - a.responded
    );
}

export const criterionAverage = (row, key) =>
  row[key + 'Count']
    ? (row[key + 'Points'] / row[key + 'Count']).toFixed(1) +
      '/10 (' +
      row[key + 'Count'] +
      ')'
    : 'Não foi possível avaliar';

function rubricHtml(rubric) {
  return (
    '<h3>Critérios da resposta</h3>' +
    (rubric
      ? ''
      : '<p>Sem avaliação registrada nos cinco critérios de 60 pontos.</p>') +
    '<ul>' +
    Object.entries(criterionLabels)
      .map(([key, name]) => {
        const item = rubric?.criteria?.[key] || {};
        const points =
          item.points == null
            ? 'Não foi possível avaliar'
            : item.points + '/' + item.maximum;
        return (
          '<li>' +
          escape(
            name +
              ' · ' +
              points +
              [item.message_id, item.observation]
                .filter(Boolean)
                .map(value => ' · ' + value)
                .join('')
          ) +
          '</li>'
        );
      })
      .join('') +
    '</ul>'
  );
}

function consolidatedHtml(rows) {
  if (!rows.length) return '';
  return (
    '<div data-rollup><section><h2>Consolidado por técnico e fila</h2>' +
    '<p>Totais dos chamados que atendem aos filtros, em todas as páginas. Um chamado conta uma vez por autor identificado. Os alertas pertencem ao chamado. Entre parênteses, o número de critérios avaliados para cada autor.</p>' +
    '<table><thead><tr>' +
    [
      'Fila',
      'Autor da resposta',
      'Respondidos',
      'Sem autoria confirmada',
      'Cordialidade',
      'Escrita',
      'Com alerta',
    ]
      .map(labelText => '<th scope="col">' + labelText + '</th>')
      .join('') +
    '</tr></thead><tbody>' +
    rows
      .map(
        row =>
          '<tr>' +
          [
            row.queue,
            row.author,
            row.responded,
            row.unidentified,
            criterionAverage(row, 'courtesy'),
            criterionAverage(row, 'writing'),
            row.alertSummary,
          ]
            .map(value => '<td>' + escape(value) + '</td>')
            .join('') +
          '</tr>'
      )
      .join('') +
    '</tbody></table><p data-empty-rollup hidden>Nenhum chamado analisado nos filtros atuais.</p></section></div>'
  );
}

function authorshipHtml(row) {
  if (!row.author_records?.length) return '';

  const assignmentLabel = (ids, emptyLabel) =>
    Array.isArray(ids) ? ids.join(', ') || emptyLabel : 'Indisponível';
  const records = row.author_records.map(record => {
    const author = authorText(record.author_id, record.author_name);
    return (
      '<li>' +
      escape(
        [
          record.id,
          author,
          authorRoles[record.role] || authorRoles.unknown,
          record.courtesy_signal && 'Sinal de cordialidade no trecho',
          record.writing_review && 'Revisar pontuação ou espaçamento',
        ]
          .filter(Boolean)
          .join(' · ')
      ) +
      '</li>'
    );
  });
  return (
    '<h3>Autoria e atribuição no GLPI</h3><dl><dt>Técnicos atribuídos</dt><dd>' +
    escape(
      assignmentLabel(row.assignment?.technician_ids, 'Sem técnico atribuído')
    ) +
    '</dd><dt>Grupos atribuídos</dt><dd>' +
    escape(assignmentLabel(row.assignment?.group_ids, 'Sem grupo atribuído')) +
    '</dd></dl><ul>' +
    records.join('') +
    '</ul>'
  );
}

export function countAnalysisResults(entries) {
  return {
    analyzed: entries.filter(row => row.status === 'analyzed').length,
    empty: entries.filter(row => row.status === 'no_public_text').length,
    failed: entries.filter(row => row.status === 'failed').length,
  };
}

const detailFields = fields =>
  '<dl>' +
  fields
    .filter(([, value]) => value != null && value !== '')
    .map(
      ([term, value]) =>
        '<dt>' + escape(term) + '</dt><dd>' + escape(value) + '</dd>'
    )
    .join('') +
  '</dl>';

function assessmentHtml(row) {
  const {
    report,
    quality_rubric: rubric,
    period,
    source_window: coverage,
    usage,
  } = row;
  const meta = row.ticket_metadata || {};
  const score = responseScore(row);
  const date = value => value && formatGlpiDate(value, period?.timezone);
  const lists = [
    ['Riscos', report?.risks],
    ['Recomendações', report?.recommendations],
    [
      'Evidências GLPI',
      report?.evidence?.map(item => item.message_id + ' · ' + item.observation),
    ],
  ].filter(([, items]) => items?.length);
  const times =
    period?.from && period?.to_exclusive
      ? [
          date(period.from),
          'até',
          date(period.to_exclusive),
          '(fim exclusivo)',
          period.timezone,
          period.partial && '· período parcial',
        ]
          .filter(Boolean)
          .join(' ')
      : null;
  return (
    '<h3>Avaliação</h3>' +
    detailFields([
      ['Resultado da análise', outcomes[row.status] || row.status],
      ['Data de abertura', date(meta.date)],
      ['Última alteração', date(meta.date_mod)],
      ['Status', states[Number(meta.status) - 1]],
      ['Prioridade', priorities[Number(meta.priority) - 1]],
      ['Data da solução', date(meta.solvedate)],
      ['Data do fechamento', date(meta.closedate)],
      ['Prazo de atendimento', date(meta.time_to_own)],
      ['Prazo de solução', date(meta.time_to_resolve)],
      ['Situação do prazo', meta.status && solutionSla(row)],
      [
        'Aberto por',
        Number(meta.users_id_recipient) > 0
          ? 'Usuário GLPI #' + meta.users_id_recipient
          : null,
      ],
      ['Técnico atribuído', assignmentText(row, 'technician')],
      ['Fila atribuída', assignmentText(row, 'group')],
      [
        'Classificação da resposta',
        classificationLabels[rubric?.classification],
      ],
      [
        rubric ? 'Nota da resposta' : 'Nota da avaliação anterior',
        score == null ? null : score + '/100',
      ],
      [
        'Pontos da resposta',
        rubric?.points != null ? rubric.points + '/' + rubric.maximum : null,
      ],
      ['Alerta de supervisão', supervision(row)],
      ['Temperatura', unassessed],
      ['Sentimento do cliente', report && label(report.customer_sentiment)],
      ['Sentimento do atendente', report && label(report.agent_sentiment)],
      ['Período analisado', times],
    ]) +
    (report?.summary
      ? '<h3>Resumo do atendimento</h3><p>' + escape(report.summary) + '</p>'
      : '') +
    lists
      .map(
        ([title, items]) =>
          '<h3>' +
          title +
          '</h3><ul>' +
          items.map(item => '<li>' + escape(item) + '</li>').join('') +
          '</ul>'
      )
      .join('') +
    (report?.limitations ? '<p>' + escape(report.limitations) + '</p>' : '') +
    (row.error ? '<p>' + escape(row.error) + '</p>' : '') +
    '<details><summary>Dados da análise</summary>' +
    detailFields([
      ['Modelo', row.model],
      ['Analisado em', date(row.analyzed_at)],
      [
        'Cobertura',
        coverage &&
          [
            coverage.analyzed_records + ' registros',
            coverage.omitted_records + ' omitidos',
            coverage.truncated_records + ' reduzidos',
          ].join(' · '),
      ],
      [
        'Tokens confirmados',
        usage &&
          [
            ['Entrada', usage.input_tokens],
            ['saída', usage.output_tokens],
            ['total', usage.total_tokens],
          ]
            .filter(([, n]) => n != null)
            .map(([key, n]) => key + ': ' + n)
            .join(' · '),
      ],
    ]) +
    '</details>'
  );
}

function conversationHtml(row) {
  const messages = row.conversation || [];
  const facts = new Map(
    (row.author_records || []).map(record => [record.id, record])
  );
  return (
    '<h3>Conversa registrada</h3>' +
    (messages.length
      ? '<ol class="timeline">' +
        messages
          .map(record => {
            const type =
              {
                Ticket: 'Pedido inicial',
                ITILFollowup: 'Acompanhamento',
                ITILSolution: 'Solução',
              }[String(record.id).split('/')[0]] || 'Registro público';
            const author = authorText(record.author_id, record.author_name);
            const signals = facts.get(record.id);
            return (
              '<li><strong>' +
              escape(type + ' · ' + record.id) +
              '</strong><div class="muted">' +
              escape(
                [
                  author,
                  authorRoles[record.role] || authorRoles.unknown,
                  record.occurred_at &&
                    formatGlpiDate(record.occurred_at, row.period?.timezone),
                ]
                  .filter(Boolean)
                  .join(' · ')
              ) +
              '</div><p>' +
              escape(record.content) +
              '</p>' +
              (record.truncated ? '<small>Trecho reduzido</small>' : '') +
              (signals?.courtesy_signal
                ? '<p>Sinal de cordialidade no trecho</p>'
                : '') +
              (signals?.writing_review
                ? '<p>Revisar pontuação ou espaçamento</p>'
                : '') +
              '</li>'
            );
          })
          .join('') +
        '</ol>'
      : '<p>' +
        (row.status === 'no_public_text'
          ? 'Sem texto público para análise.'
          : 'Texto público indisponível nesta análise.') +
        '</p>') +
    (messages.length ? '' : authorshipHtml(row))
  );
}

const validMonth = date => {
  const match = /^(\d{4}-(?:0[1-9]|1[0-2]))-\d{2}/.exec(date || '');
  return match?.[1] || '';
};

function ticketMonths(row, filters) {
  const period = row.period?.scope === 'ticket' ? null : row.period;
  const from = filters?.from || period?.from;
  const to = filters?.to || period?.to_exclusive;
  return [
    ...new Set(
      [
        row.ticket_metadata?.date,
        row.ticket_metadata?.date_mod,
        ...(row.conversation || []).map(record => record.occurred_at),
        ...(row.author_records || []).map(record => record.occurred_at),
      ]
        .filter(date => {
          if (!validMonth(date)) return false;
          const native = date.replace('T', ' ').slice(0, 19);
          return (
            (!from || native >= from.replace('T', ' ').slice(0, 19)) &&
            (!to || native < to.replace('T', ' ').slice(0, 19))
          );
        })
        .map(validMonth)
    ),
  ];
}

function ticketTemplate(row, index) {
  const heading = [
    'Chamado #' + row.ticket_id,
    row.ticket_metadata?.title || row.title,
  ]
    .filter(Boolean)
    .join(' · ');
  const panes = [
    ['assessment', 'Avaliação', assessmentHtml(row)],
    ['criteria', 'Critérios', rubricHtml(row.quality_rubric)],
    ['conversation', 'Conversa registrada', conversationHtml(row)],
  ];
  return (
    '<template id="detail-' +
    index +
    '"><header><h2 id="detail-heading">' +
    escape(heading) +
    '</h2><form method="dialog"><button type="submit">Fechar</button></form></header>' +
    '<div role="tablist" aria-label="Detalhe da análise">' +
    panes
      .map(
        ([id, title], i) =>
          '<button type="button" role="tab" data-section="' +
          id +
          '" id="tab-' +
          id +
          '" aria-controls="panel-' +
          id +
          '" aria-selected="' +
          (i === 0) +
          '" tabindex="' +
          (i === 0 ? '0' : '-1') +
          '">' +
          title +
          '</button>'
      )
      .join('') +
    '</div>' +
    panes
      .map(
        ([id, , body], i) =>
          '<section tabindex="0" role="tabpanel" id="panel-' +
          id +
          '" aria-labelledby="tab-' +
          id +
          '"' +
          (i ? ' hidden' : '') +
          '>' +
          body +
          '</section>'
      )
      .join('') +
    '</template>'
  );
}

const monthLabel = key =>
  new Intl.DateTimeFormat('pt-BR', {
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  }).format(new Date(key + '-01T12:00:00Z'));
const metricLabels = {
  matched: 'Chamados',
  within: 'Resolvidos no prazo',
  late: 'Resolvidos após o prazo',
  overdue: 'Em aberto com prazo vencido',
  reviewed: 'Chamados com nota',
};
const slaMetrics = {
  'Resolvido no prazo': 'within',
  'Resolvido após o prazo': 'late',
  'Em aberto com prazo vencido': 'overdue',
  'Em aberto · prazo vigente': 'current',
};

export function analysisReportHtml(
  entries,
  generatedAt = new Date().toISOString(),
  batch = null
) {
  const sorted = [...entries].sort(
    (a, b) => Number(a.ticket_id) - Number(b.ticket_id)
  );
  const items = sorted.map(row => ({
    row,
    months: ticketMonths(row, batch?.filters),
    sla: solutionSla(row),
    cells: analysisReportCells(row),
  }));
  const months = [...new Set(items.flatMap(item => item.months))].sort();
  const counts = countAnalysisResults(entries);
  const groups = summarizeTechnicians(sorted);
  const groupIndex = new Map(groups.map((item, index) => [item.key, index]));
  const counterFields = [
    'responded',
    'unidentified',
    'courtesyPoints',
    'courtesyCount',
    'writingPoints',
    'writingCount',
    'alerts',
    'unknownAlerts',
  ];
  const monthTabs = ['', ...months]
    .map((key, index) => {
      const title = key ? 'Chamados de ' + monthLabel(key) : 'Visão geral';
      return `<button type="button" role="tab" id="month-${index}" data-month="${key}"
      aria-controls="period-panel" aria-selected="${index === 0}" tabindex="${index ? -1 : 0}">${title}</button>`;
    })
    .join('');
  const choices = [...new Set(items.map(({ sla }) => sla))]
    .sort()
    .map(sla => `<option>${escape(sla)}</option>`)
    .join('');
  const ticketRows = items
    .map(({ row, months: keys, sla, cells }, index) => {
      let basis = 'unassessed';
      if (row.quality_rubric) basis = 'rubric';
      else if (responseScore(row) != null) basis = 'general';
      const tone =
        {
          excellent: 'positive',
          good: 'positive',
          regular: 'warning',
          poor: 'critical',
          terrible: 'critical',
        }[row.quality_rubric?.classification] || '';
      const content = cells
        .map((cell, column) => {
          if (column === 1) {
            const action = escape('Ver análise do chamado #' + row.ticket_id);
            return `<th scope="row">${escape(cell)}<button type="button" data-detail="${index}" aria-label="${action}">Ver análise</button></th>`;
          }
          if (column === 2)
            return `<td><span class="pill ${tone}">${escape(cell)}</span></td>`;
          return `<td>${escape(cell)}</td>`;
        })
        .join('');
      const contributions = summarizeTechnicians([row]).map(item => [
        groupIndex.get(item.key),
        Object.fromEntries(counterFields.map(field => [field, item[field]])),
      ]);
      return `<tr data-ticket="${index}" data-months="${keys.join(' ')}" data-opened="${validMonth(row.ticket_metadata?.date)}"
      data-contributions="${escape(JSON.stringify(contributions))}"
      data-basis="${basis}" data-sla="${escape(sla)}" data-metric="${slaMetrics[sla] || ''}" data-reviewed="${responseScore(row) != null}">${content}</tr>`;
    })
    .join('');
  const summaries = consolidatedHtml(groups);
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(16)), byte =>
    byte.toString(16).padStart(2, '0')
  ).join('');
  const batchPeriod = batch?.filters?.from
    ? ` Período de ${escape(batch.filters.from)} até ${escape(batch.filters.to)} (data final exclusiva).`
    : '';
  const batchInfo = batch
    ? `<p>Lote #${escape(batch.id)} · ${entries.length} de ${escape(batch.total)} chamados visíveis.${batchPeriod}</p>`
    : '';
  const metrics = Object.entries(metricLabels)
    .map(
      ([key, title]) =>
        `<div><span>${title}</span><strong data-count="${key}">—</strong></div>`
    )
    .join('');
  const headers = analysisReportColumns
    .map(column => `<th scope="col">${column}</th>`)
    .join('');
  const scopeFilter = months.length
    ? `<label>Recorte<select id="scope"><option value="activity">Atividade registrada no mês</option><option value="opened">Abertos no mês</option></select></label>`
    : '';
  return `<!doctype html>
<html lang="pt-BR"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; base-uri 'none'; form-action 'none'">
<title>Análise dos atendimentos · Service Desk GLPI</title><style nonce="${nonce}">${reportStyle}</style>
</head><body><main>
  <header>
    <p class="context">Service Desk · GLPI Branef</p><h1>Análise dos atendimentos</h1>
    <p class="muted">Gerado em ${escape(generatedAt)} · ${counts.analyzed} ${counts.analyzed === 1 ? 'análise concluída' : 'análises concluídas'} · ${counts.empty} sem texto público · ${counts.failed} ${counts.failed === 1 ? 'falha' : 'falhas'}</p>
    ${batchInfo}
  </header>
  <nav role="tablist" aria-label="Período do relatório">${monthTabs}</nav>
  <section id="period-panel" role="tabpanel" aria-labelledby="month-0">
    <div class="metrics">${metrics}</div>
    <section class="card" aria-label="Lista de chamados">
      <div class="filters">
        <label>Buscar chamado, pessoa ou fila<input type="search" autocomplete="off"></label>
        <label>Base da avaliação<select id="basis">
          <option value="">Todas</option><option value="rubric">Critérios de 60 pontos</option>
          <option value="general">Nota geral sem critérios</option><option value="unassessed">Sem avaliação</option>
        </select></label>
        ${scopeFilter}
        <label>SLA de solução<select id="sla"><option value="">Todos</option>${choices}</select></label>
      </div>
      <p id="result-count" aria-live="polite"></p>
      <div class="scroll"><table><thead><tr>${headers}</tr></thead><tbody>${ticketRows}</tbody></table></div>
      <div id="pager" hidden><button type="button" id="previous">Anterior</button><span id="page"></span><button type="button" id="next">Próxima</button></div>
    </section>
    ${summaries}
  </section>
  <details class="card"><summary>Como ler a avaliação</summary>
    <p>A avaliação da resposta usa cinco critérios, com até 60 pontos convertidos em nota de 0 a 100. O sentimento é inferido dos textos públicos. A satisfação declarada exige resposta a uma pesquisa.</p>
    <p>A seleção por mês considera a abertura, a última alteração e os registros públicos disponíveis. A situação do prazo em chamados abertos usa a data da análise.</p>
  </details>
  ${sorted.map(ticketTemplate).join('')}
  <dialog aria-labelledby="detail-heading"></dialog>
</main><script nonce="${nonce}">${reportControls}</script></body></html>`;
}
export function analysisReportCsv(entries) {
  const cell = value => {
    let text = String(value ?? '');
    if (/^[=+@\-\t\r]/.test(text)) text = "'" + text;
    return '"' + text.replaceAll('"', '""') + '"';
  };
  const headers = [
    'Chamado',
    'Título',
    'Resultado',
    'Sentimento cliente',
    'Sentimento atendente',
    'Qualidade',
    'Resumo',
    'Modelo',
    'Analisado em',
    'Registros analisados',
    'Registros omitidos',
    'Textos reduzidos',
    'Tokens entrada',
    'Tokens saída',
    'Tokens total',
    'Pontos da resposta (até 60)',
    'Classificação da resposta',
  ];
  return (
    '\uFEFF' +
    [
      headers,
      ...[...entries]
        .sort((a, b) => Number(a.ticket_id) - Number(b.ticket_id))
        .map(x => [
          x.ticket_id,
          x.title,
          x.status,
          x.report ? label(x.report.customer_sentiment) : '',
          x.report ? label(x.report.agent_sentiment) : '',
          responseScore(x),
          x.report?.summary || x.error,
          x.model,
          x.analyzed_at,
          x.source_window?.analyzed_records,
          x.source_window?.omitted_records,
          x.source_window?.truncated_records,
          x.usage?.input_tokens,
          x.usage?.output_tokens,
          x.usage?.total_tokens,
          x.quality_rubric?.points,
          classificationLabels[x.quality_rubric?.classification],
        ]),
    ]
      .map(row => row.map(cell).join(';'))
      .join('\r\n')
  );
}
