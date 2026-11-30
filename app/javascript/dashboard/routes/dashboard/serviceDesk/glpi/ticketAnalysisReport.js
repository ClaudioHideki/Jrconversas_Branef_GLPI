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

export function summarizeTechnicians(entries) {
  const groups = new Map();
  entries
    .filter(row => row.status === 'analyzed')
    .forEach(row => {
      const ids = row.assignment?.group_ids;
      const queue = Array.isArray(ids)
        ? [...new Set(ids)]
            .sort()
            .map(id => 'Fila #' + id)
            .join(' / ') || 'Sem fila atribuída'
        : 'Fila não identificada';
      const byAuthor = new Map();
      (row.author_records || []).forEach(record => {
        if (
          record.role !== 'operator' ||
          !record.author_id ||
          !/^ITIL(?:Followup|Solution)\//.test(record.id)
        )
          return;
        const records = byAuthor.get(record.author_id) || [];
        records.push(record);
        byAuthor.set(record.author_id, records);
      });
      if (!byAuthor.size) byAuthor.set(null, []);
      byAuthor.forEach((records, authorId) => {
        const key = JSON.stringify([queue, authorId]);
        const item = groups.get(key) || {
          key,
          queue,
          author: authorId
            ? 'Autor GLPI #' + authorId
            : 'Autor não identificado',
          responded: 0,
          unidentified: 0,
          courtesyPoints: 0,
          courtesyCount: 0,
          writingPoints: 0,
          writingCount: 0,
          alerts: 0,
        };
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
        if (row.supervision_alert ?? Boolean(row.report?.risks?.length))
          item.alerts += 1;
        groups.set(key, item);
      });
    });
  return [...groups.values()].sort(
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
  if (!rubric) return '';
  return (
    '<h3>Critérios da resposta</h3><ul>' +
    Object.entries(criterionLabels)
      .map(([key, name]) => {
        const item = rubric.criteria?.[key];
        if (!item) return '';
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

function consolidatedHtml(entries) {
  const rows = summarizeTechnicians(entries);
  if (!rows.length) return '';
  return (
    '<section><h2>Consolidado por técnico e fila</h2>' +
    '<p>Um chamado conta uma vez por autor identificado. Os alertas pertencem ao chamado. Entre parênteses, o número de critérios avaliados para cada autor.</p>' +
    '<table style="width:100%;text-align:left;border-spacing:10px"><thead><tr>' +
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
            row.alerts,
          ]
            .map(value => '<td>' + escape(value) + '</td>')
            .join('') +
          '</tr>'
      )
      .join('') +
    '</tbody></table></section>'
  );
}

function authorshipHtml(row) {
  if (!row.author_records?.length) return '';

  const assignmentLabel = (ids, emptyLabel) =>
    Array.isArray(ids) ? ids.join(', ') || emptyLabel : 'Indisponível';
  const records = row.author_records.map(record => {
    const author = record.author_id
      ? 'Autor GLPI #' + record.author_id
      : 'Autor não identificado';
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

export function analysisReportHtml(
  entries,
  generatedAt = new Date().toISOString(),
  batch = null
) {
  const counts = countAnalysisResults(entries);
  const sections = [...entries]
    .sort((a, b) => Number(a.ticket_id) - Number(b.ticket_id))
    .map(row => {
      const r = row.report;
      const w = row.source_window;
      const u = row.usage;
      return (
        '<section><h2>Chamado #' +
        escape(row.ticket_id) +
        ' · ' +
        escape(row.title || '') +
        '</h2>' +
        (!r
          ? '<p>' +
            escape(
              row.status === 'no_public_text'
                ? 'Sem texto público para análise.'
                : 'Análise não concluída: ' + (row.error || row.status)
            ) +
            '</p>'
          : '<p>' +
            escape(r.summary) +
            '</p><dl><dt>Cliente</dt><dd>' +
            label(r.customer_sentiment) +
            '</dd><dt>Atendente</dt><dd>' +
            label(r.agent_sentiment) +
            '</dd><dt>' +
            (row.quality_rubric ? 'Nota da resposta' : 'Qualidade') +
            '</dt><dd>' +
            escape(
              responseScore(row) == null
                ? 'Não foi possível avaliar'
                : responseScore(row) + '/100'
            ) +
            (row.quality_rubric?.points == null
              ? ''
              : escape(
                  ' · ' +
                    row.quality_rubric.points +
                    '/60 · ' +
                    classificationLabels[row.quality_rubric.classification]
                )) +
            '</dd><dt>Modelo</dt><dd>' +
            escape(row.model) +
            '</dd><dt>Analisado em</dt><dd>' +
            escape(row.analyzed_at) +
            '</dd><dt>Cobertura</dt><dd>' +
            escape(w?.analyzed_records) +
            ' registros; ' +
            escape(w?.omitted_records) +
            ' omitidos; ' +
            escape(w?.truncated_records) +
            ' reduzidos.</dd><dt>Tokens confirmados</dt><dd>Entrada: ' +
            escape(u?.input_tokens) +
            '; saída: ' +
            escape(u?.output_tokens) +
            '; total: ' +
            escape(u?.total_tokens) +
            '</dd></dl>' +
            ['risks', 'recommendations']
              .map(
                (key, i) =>
                  '<h3>' +
                  ['Riscos', 'Recomendações'][i] +
                  '</h3><ul>' +
                  (r[key] || [])
                    .map(x => '<li>' + escape(x) + '</li>')
                    .join('') +
                  '</ul>'
              )
              .join('') +
            '<h3>Evidências GLPI</h3><ul>' +
            (r.evidence || [])
              .map(
                x =>
                  '<li>' +
                  escape(x.message_id) +
                  ': ' +
                  escape(x.observation) +
                  '</li>'
              )
              .join('') +
            '</ul>' +
            rubricHtml(row.quality_rubric) +
            authorshipHtml(row) +
            '<p>' +
            escape(r.limitations) +
            '</p>') +
        '</section>'
      );
    })
    .join('');
  return (
    '<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; img-src &#39;none&#39;"><title>Análise dos chamados</title><style>body{font:15px Arial,sans-serif;max-width:1000px;margin:32px auto;color:#16243b;line-height:1.5;padding:0 20px}section{border-top:1px solid #ccd5e0;margin-top:24px;padding-top:12px;break-inside:avoid}dl{display:grid;grid-template-columns:180px 1fr;gap:6px}dd{margin:0}p,li{white-space:pre-wrap;overflow-wrap:anywhere}@media print{body{margin:0;max-width:none}}</style><h1>Análise de sentimento dos chamados</h1><p>Gerado em ' +
    escape(generatedAt) +
    '. ' +
    entries.length +
    ' chamado(s).</p><p>Concluídos: ' +
    counts.analyzed +
    ' · Sem texto público: ' +
    counts.empty +
    ' · Falhas: ' +
    counts.failed +
    '</p>' +
    (batch
      ? '<p>Lote #' +
        escape(batch.id) +
        ' · ' +
        entries.length +
        ' de ' +
        escape(batch.total) +
        ' chamados visíveis.' +
        (batch.filters.from
          ? ' Período de ' +
            escape(batch.filters.from) +
            ' até ' +
            escape(batch.filters.to) +
            ' (data final exclusiva).'
          : '') +
        '</p>'
      : '') +
    '<p>Análise inferida dos textos públicos disponíveis.</p>' +
    (batch ? consolidatedHtml(entries) : '') +
    sections +
    '</html>'
  );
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
