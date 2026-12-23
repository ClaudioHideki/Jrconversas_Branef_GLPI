<script setup>
import { ref, computed, onMounted, onBeforeUnmount, watch } from 'vue';
import operationLabels from '../../../../i18n/locale/en/jrcGlpi.json';
import { createServiceDeskGlpiClient } from 'dashboard/api/serviceDeskGlpi';
import {
  agentOptions,
  divergent,
  excellentLow,
  fullCriteriaLow,
  reviewState,
  periodRange,
  selectTickets,
  panel,
  groupBy,
  low,
  review,
  csvCell,
  awaitReview,
  sourcePath,
} from './branefMetrics';

const props = defineProps({ accountId: { type: Number, required: true } });
const labels = Object.freeze({
  all: 'Todos',
  dateBasis: 'Usar data de',
  additional: 'Mais filtros',
  withDeadline: 'Com prazo',
  withoutDeadline: 'Sem prazo',
  overdue: 'Prazo excedido no GLPI',
  linked: 'Com protocolo JRC',
  shared:
    'Um chamado com mais de um técnico aparece na linha de cada um e conta uma vez no total.',
  analysis: 'Análise de chamados no GLPI',
  responsible: 'Responsáveis no GLPI',
  original: 'Relatório de origem',
  priority: 'Prioridade',
  type: 'Tipo',
  link: 'Vínculo JRC',
  onlyLow: 'CSAT baixo',
  csatSource: { chat: 'Chat', survey: 'Pesquisa por link' },
  full: 'CSAT baixo · 5/5 critérios',
  fullColumn: 'Nota baixa · 5/5',
  insufficient: 'CSAT baixo · diálogo insuficiente',
  monthly:
    'Para a revisão mensal, filtre pelo encerramento JRC e pelo atendente. O destaque 5/5 exige pontuação máxima nos cinco critérios, autoria confirmada e evidências no texto analisado. A nota do cliente é preservada. Confira o contexto antes de decidir sobre a comissão.',
  excellent: 'CSAT baixo · diálogo excelente',
  nicoChat: 'NICO · chat',
  quality: 'Qualidade da conversa',
  noQuality: 'Sem pontuação completa para este diálogo.',
  multiple: 'Não foi possível atribuir todo o diálogo a um único agente.',
  disabled: 'Pontuação do diálogo desativada nesta conta.',
  customerScore:
    'A nota original do cliente permanece no CSAT. O NICO avalia separadamente as respostas do agente.',
  investigate: 'Revisar notas baixas',
  cancel: 'Interromper após o atual',
  reviewInfo:
    'Revisão opcional do texto público de protocolos encerrados. Cada nova análise usa a cota do NICO. O resultado vale nesta consulta.',
  coverage: 'Indexados / observados',
  access: 'Consultar acessos do GLPI',
  permitted: 'Com permissão no perfil',
  restricted: 'Restritas',
  undecided: 'Sem confirmação',
  accessNote:
    'A permissão do perfil ainda depende da verificação de cada item no GLPI.',
  accessError: 'A consulta de permissões não está disponível.',
  noAgent: 'Sem agente JRC identificado',
  reset: 'Limpar filtros',
  results: 'Ver chamados',
  period: 'Período de abertura',
  status: 'Status GLPI',
  filterLabel: 'Filtrar detalhes',
  searchHint: 'Número, título, protocolo ou agente',
  painelOperacionalBranef: 'Chamados e qualidade do atendimento',
  chamadosPorDataDeAberturaNo:
    'Chamados da última coleta autorizada do GLPI · Atualização em',
  atualizarPainel: 'Recarregar dados coletados',
  avisoColeta:
    'Chamados posteriores à coleta podem faltar neste período. Recarregar o painel não inicia uma coleta. Para conferir um chamado recente, consulte o GLPI no Service Desk.',
  baixarCsv: 'Baixar CSV',
  carregandoChamados: 'Carregando chamados…',
  dadosIndisponiveisConfiraAPermissaoDe:
    'Dados indisponíveis. Confira a permissão de relatórios e a última coleta no Service Desk.',
  dadosParciais: 'Dados parciais.',
  registrosSemDataDeAberturaFicaram:
    'sem a data selecionada. Visíveis em Todos os períodos.',
  de: 'De',
  ate: 'Até',
  pesquisar: 'Pesquisar',
  agruparPor: 'Agrupar por',
  confiraAsDatasDoPeriodo: 'Confira as datas do período.',
  removerFiltro: '· Remover filtro ×',
  outros: 'Outros',
  chamadosAnterioresAoPeriodoAindaEstao:
    'chamados anteriores ao período ainda estão em carteira. A taxa considera somente os abertos no período.',
  abertosEResolvidos: '· volume e qualidade',
  anterior: 'Anterior',
  proximo: 'Próximo',
  abertos: 'Chamados',
  resolvidos: 'Resolvidos',
  resolucao: 'Resolução',
  dias: 'Dias',
  sla: 'SLA',
  csat: 'CSAT',
  notas12: 'Notas 1–2',
  nico: 'NICO',
  chamadosEAvaliacoes: 'Chamados e avaliações ·',
  todosOsChamados: 'Todos os chamados',
  emCarteira: 'Em carteira',
  resolvidosAposOPrazo: 'Resolvidos após o prazo',
  comCsat: 'Com CSAT',
  notasBaixas1E2: 'Notas baixas · 1 e 2',
  divergencias: 'Divergências',
  nenhumChamadoParaOsFiltrosSelecionados:
    'Nenhum chamado para os filtros selecionados.',
  chamado: 'Chamado',
  entidadeECategoria: 'Entidade e categoria',
  atendenteETecnico: 'Atendente e técnico',
  statusEPrazo: 'Status e prazo',
  nicoGlpi: 'NICO · GLPI',
  revisao: 'Revisão',
  jrc: 'JRC ·',
  glpi: 'GLPI ·',
  dialogo: 'Diálogo ·',
  mensagens: 'mensagens',
  mensagem: 'Mensagem #',
  proxima: 'Próxima',
  criteriosEFontes: 'Critérios e fontes',
  slaDeSolucaoComparaAData:
    'SLA de solução compara a data de solução com o prazo registrado no GLPI. Dias corridos entre abertura e solução. Primeira resposta usa o primeiro acompanhamento público de técnico identificado nas análises integrais.',
  csatConsideraNotas4E5:
    'CSAT considera notas 4 e 5 sobre as respostas dos protocolos vinculados. Notas 1 e 2 pedem revisão. A percepção do cliente permanece registrada.',
  nicoUsaAUltimaAnaliseEm:
    'A nota GLPI vem da análise da versão coletada. A nota do chat usa somente respostas públicas atribuíveis ao atendente do protocolo. Compreensão 15, cordialidade 10, clareza 10, escrita 10 e encaminhamento 15. O total de 60 é convertido para 100.',
  haDivergenciaComNota1Ou:
    'CSAT baixo corresponde a 1 ou 2. Uma revisão do diálogo com os cinco critérios pontuados e nota ≥ 90 indica atendimento excelente. Nota ≥ 80 e CSAT baixo sinalizam divergência. Sem nota de diálogo, o GLPI e o sentimento são apenas sinais de triagem. Revise o contexto antes de concluir. A revisão do chat considera até 100 mensagens públicas deste protocolo e vale nesta consulta.',
});
const timezone = 'America/Sao_Paulo';
const localDay = new Intl.DateTimeFormat('sv-SE', { timeZone: timezone });
const today = localDay.format(new Date());
const from = ref('');
const to = ref('');
const dateBasis = ref('day');
const dateChoices = {
  day: 'Abertura GLPI',
  attendance_day: 'Início no JRC',
  closed_day: 'Encerramento JRC',
};
const criteria = {
  understanding: 'Compreensão',
  courtesy: 'Cordialidade',
  clarity: 'Clareza',
  writing: 'Escrita',
  follow_through: 'Encaminhamento',
};
const coverage = ref(null);
const accesses = ref(null);
const checkingAccess = ref(false);
const batch = ref(null);
const rubricEnabled = ref(false);
const emptyFilters = () => ({
  query: '',
  type: '',
  link: '',
  priority: '',
  agent: '',
  technician: '',
  status: '',
  entity: '',
  queue: '',
  category: '',
});
const filters = ref(emptyFilters());
const periods = [
  ['all', 'Todos os períodos'],
  ['month', 'Mês atual'],
  ['previous', 'Mês anterior'],
  ['7', '7 dias'],
  ['30', '30 dias'],
  ['90', '90 dias'],
];
const detailList = ref(null);
const dimension = ref('agent');
const subgroup = ref('');
const tab = ref('all');
const page = ref(1);
const groupPage = ref(1);
const records = ref([]);
const state = ref('loading');
const date = ref('');
const busy = ref(null);
const message = ref('');
const controller = new AbortController();
const { signal } = controller;
let binding = null;
const api = createServiceDeskGlpiClient(() => binding);
const dimensions = {
  entity: 'Entidade',
  agent: 'Atendente JRC',
  technician: 'Técnico GLPI',
  profile: 'Perfil JRC',
  category: 'Categoria',
  queue: 'Fila GLPI',
  day: 'Dia',
  week: 'Semana',
  month: 'Mês',
  year: 'Ano',
};
const statuses = [
  '—',
  'Novo',
  'Em atendimento',
  'Planejado',
  'Pendente',
  'Solucionado',
  'Fechado',
];
const sentiments = {
  positive: 'Positivo',
  negative: 'Negativo',
  neutral: 'Neutro',
  mixed: 'Misto',
  insufficient_data: 'Inconclusivo',
};
const format = (n, suffix = '') =>
  Number.isFinite(n)
    ? n.toLocaleString('pt-BR', { maximumFractionDigits: 2 }) + suffix
    : '—';
const pctWidth = (n, total) => String((100 * n) / total) + '%';
const pct = n => format(n, '%');
const localDate = value =>
  value ? new Date(value).toLocaleString('pt-BR', { timeZone: timezone }) : '—';
const dayLabel = day => (day ? day.split('-').reverse().join('/') : '—');
const groupLabel = label =>
  ['day', 'month', 'week'].includes(dimension.value) ? dayLabel(label) : label;
const invalid = computed(
  () => Boolean(from.value) !== Boolean(to.value) || from.value > to.value
);
const beyondCollection = computed(() => {
  if (!date.value || invalid.value) return false;
  const collected = Date.parse(date.value);
  return (
    Number.isFinite(collected) &&
    (to.value || today) > localDay.format(collected)
  );
});
function setPeriod(key) {
  [from.value, to.value] = periodRange(key, today);
}
function isPeriod(key) {
  const [start, end] = periodRange(key, today);
  return start === from.value && end === to.value;
}
function resetFilters() {
  filters.value = emptyFilters();
  dateBasis.value = 'day';
  setPeriod('all');
  tab.value = 'all';
  dimension.value = 'agent';
  subgroup.value = '';
  groupPage.value = 1;
  page.value = 1;
}
async function load() {
  state.value = 'loading';
  coverage.value = null;
  accesses.value = null;
  message.value = '';
  records.value = [];
  try {
    const { data } = await api.get(props.accountId, 'context', {}, signal);
    if (!data.branef_workspace || !data.can_analyze_batch) throw Error();
    binding = data;
    const result = (
      await api.get(props.accountId, 'branef_dashboard', {}, signal)
    ).data;
    const names = new Map(data.entities.map(e => [Number(e.id), e.name]));
    const agentLabels = new Map(
      agentOptions(result.items).map(item => [item.key, item.label])
    );
    records.value = result.items
      .map(x => ({
        ...x,
        agent: agentLabels.get(String(x.agent_id)) || x.agent,
        entity: sourcePath(names.get(Number(x.entity_id)) || x.entity),
        category: sourcePath(x.category),
        queue: sourcePath(x.queue),
        profile:
          { administrator: 'Administrador', agent: 'Atendente' }[x.profile] ||
          x.profile,
      }))
      .sort((a, b) => b.id - a.id);
    state.value = result.state;
    coverage.value = result.coverage;
    rubricEnabled.value = result.rubric_enabled === true;
    date.value = result.collected_at;
  } catch {
    state.value = 'error';
  }
}
onMounted(load);
onBeforeUnmount(() => controller.abort());
const agents = computed(() => agentOptions(records.value));
const filterOptions = computed(() => {
  function choices(key) {
    const values = records.value.flatMap(x =>
      key === 'technician' ? x.technicians || [x.technician] : [x[key]]
    );
    return [...new Set(values.filter(Boolean))]
      .sort((a, b) => a.localeCompare(b, 'pt-BR'))
      .map(label => ({ key: label, label }));
  }
  return {
    agent: [...agents.value, { key: 'none', label: labels.noAgent }],
    technician: choices('technician'),
    status: statuses
      .slice(1)
      .map((label, i) => ({ key: String(i + 1), label })),
    queue: choices('queue'),
    entity: choices('entity'),
    category: choices('category'),
    priority: [
      'Muito baixa',
      'Baixa',
      'Média',
      'Alta',
      'Muito alta',
      'Crítica',
    ].map((label, i) => ({ key: String(i + 1), label })),
    type: [
      { key: '1', label: 'Incidente' },
      { key: '2', label: 'Requisição' },
    ],
    link: [
      { key: 'yes', label: 'Com protocolo' },
      { key: 'no', label: 'Sem vínculo único' },
    ],
  };
});
const expandedFilters = ref(false);
const secondary = ['category', 'priority', 'type', 'link'];
const secondaryCount = computed(
  () => secondary.filter(key => filters.value[key]).length
);
const searched = computed(() => selectTickets(records.value, filters.value));
const missing = computed(
  () => searched.value.filter(x => !x[dateBasis.value]).length
);
const groups = computed(() =>
  groupBy(
    panel(searched.value, from.value, to.value, dateBasis.value).rows,
    dimension.value,
    dateBasis.value
  )
);
const groupRows = computed(() =>
  groups.value.slice((groupPage.value - 1) * 6, groupPage.value * 6)
);
const maxTotal = computed(() => Math.max(1, ...groups.value.map(x => x.total)));
const report = computed(() => {
  const selected = groups.value.find(x => x.label === subgroup.value);
  if (!selected)
    return panel(searched.value, from.value, to.value, dateBasis.value);
  if (dimension.value === 'technician') return selected;
  const matching = searched.value.filter(
    x => (x[dimension.value] || 'Não identificado') === subgroup.value
  );
  return ['day', 'week', 'month', 'year'].includes(dimension.value)
    ? selected
    : panel(matching, from.value, to.value, dateBasis.value);
});
const indicatorRows = computed(() => {
  const r = report.value;
  return [
    [labels.withDeadline, r.withDeadline],
    [labels.withoutDeadline, r.total - r.withDeadline],
    [labels.overdue, r.exceeded],
    [labels.linked, r.linked],
  ];
});
const tiles = computed(() => {
  const a = report.value;
  return [
    [
      from.value ? 'Chamados no período' : 'Chamados na coleta',
      format(a.total),
      'bg-n-blue-2 text-n-blue-11',
      format(a.fresh) + ' novos',
    ],
    [
      'Solucionados e fechados',
      format(a.solved),
      'bg-n-teal-2 text-n-teal-11',
      pct(a.rate) + ' de resolução',
    ],
    [
      'Em carteira',
      format(a.total - a.solved),
      'bg-n-amber-2 text-n-amber-11',
      a.ongoing + ' em atendimento ou planejados · ' + a.pending + ' pendentes',
    ],
    [
      'Resolução média',
      format(a.days, a.days === 1 ? ' dia' : ' dias'),
      'bg-n-violet-2 text-n-violet-11',
      a.rows.filter(x => Number.isFinite(x.days)).length + ' com duração',
    ],
    [
      'SLA de solução',
      pct(a.sla),
      'bg-n-teal-2 text-n-teal-11',
      a.measured + ' com prazo e solução',
    ],
    [
      'Primeira resposta',
      format(a.minutes, ' min'),
      'bg-n-blue-2 text-n-blue-11',
      a.rows.filter(x => Number.isFinite(x.minutes)).length + ' com evidência',
    ],
    [
      'CSAT positivo',
      pct(a.csat),
      'bg-n-violet-2 text-n-violet-11',
      a.answers +
        (a.answers === 1 ? ' resposta · ' : ' respostas · ') +
        a.low +
        (a.low === 1 ? ' nota baixa' : ' notas baixas'),
    ],
    [
      'NICO · respostas GLPI',
      format(a.score, '/100'),
      'bg-n-ruby-2 text-n-ruby-11',
      a.rows.filter(x => Number.isFinite(x.score)).length +
        ' com nota · ' +
        a.divergent +
        ' divergências',
    ],
  ];
});
const filtered = computed(() =>
  report.value.rows.filter(row => {
    if (tab.value === 'low') return low(row);
    if (tab.value === 'answered') return !!row.rating;
    if (tab.value === 'alert') return divergent(row);
    if (tab.value === 'excellent') return excellentLow(row);
    if (tab.value === 'full') return fullCriteriaLow(row);
    if (tab.value === 'insufficient')
      return low(row) && row.qualityScope === 'insufficient_dialogue';
    if (tab.value === 'late') return row.on_time === false;
    if (tab.value === 'open') return row.status < 5;
    return true;
  })
);
const visible = computed(() =>
  filtered.value.slice((page.value - 1) * 15, page.value * 15)
);
watch(
  [from, to, dateBasis, () => ({ ...filters.value }), dimension, records],
  () => {
    subgroup.value = '';
    groupPage.value = 1;
  }
);
watch([filtered, tab, subgroup], () => {
  page.value = 1;
});
async function loadAccess() {
  checkingAccess.value = true;
  try {
    const { data } = await api.get(props.accountId, 'capabilities', {}, signal);
    const summary = { permitted: [], restricted: [], undecided: [] };
    data.operations.forEach(item => {
      let key = 'undecided';
      if (!item.permitted || item.source_allowed === false) key = 'restricted';
      else if (item.source_checked && item.source_allowed === true)
        key = 'permitted';
      const name =
        operationLabels.JRC_GLPI.operations[
          item.operation.replaceAll('.', '_')
        ];
      summary[key].push(name || item.operation);
    });
    accesses.value = summary;
  } catch {
    accesses.value = 'error';
  } finally {
    checkingAccess.value = false;
  }
}
const lowToReview = computed(() =>
  filtered.value.filter(
    row => low(row) && row.protocol && row.closed_day && !row.evidence
  )
);
const sla = row => {
  if (typeof row.on_time !== 'boolean') return 'Não medido';
  return row.on_time ? 'No prazo' : 'Em atraso';
};
async function analyze(row) {
  if (busy.value) return;
  busy.value = row.id;
  message.value = '';
  try {
    const result = await awaitReview(
      poll =>
        api.reviewAttendance(
          props.accountId,
          row.id,
          row.protocol,
          signal,
          poll
        ),
      () =>
        new Promise(resolve => {
          setTimeout(resolve, 2500);
        })
    );
    row.dialogueScore = result.quality?.score ?? null;
    row.quality = result.quality;
    row.qualityScope = result.quality_scope;
    row.fullDialogue = result.full_dialogue;
    row.verifiedAgent = result.verified_agent;
    row.chat = result.sentiment;
    row.evidence = result.evidence;
    row.count = result.count;
  } catch {
    message.value =
      'Não foi possível revisar o diálogo do #' +
      row.id +
      '. Verifique o acesso, o histórico público e o processamento do NICO.';
  } finally {
    busy.value = null;
  }
}
async function reviewLow() {
  if (batch.value || busy.value || invalid.value) return;
  const queue = lowToReview.value;
  if (!queue.length) return;
  batch.value = { total: queue.length, done: 0, failed: 0, cancelled: false };
  const progress = batch.value;
  while (progress.done < progress.total) {
    const row = queue[progress.done];
    if (progress.cancelled || signal.aborted) break;
    // One protocol at a time. Only the operator's explicit action can start a review.
    // eslint-disable-next-line no-await-in-loop
    await analyze(row);
    progress.done += 1;
    if (!row.evidence) {
      progress.failed += 1;
      break;
    }
  }
  message.value =
    'Revisão de notas baixas · ' +
    (progress.done - progress.failed) +
    ' de ' +
    progress.total +
    ' concluídas.' +
    (progress.failed
      ? ' Interrompida por erro. Confira o acesso e a cota do NICO.'
      : '');
  batch.value = null;
}
function saveCsv(lines, scope) {
  const url = URL.createObjectURL(
    new Blob(
      ['\uFEFF' + lines.map(line => line.map(csvCell).join(';')).join('\r\n')],
      { type: 'text/csv;charset=utf-8' }
    )
  );
  const link = document.createElement('a');
  link.href = url;
  link.download =
    'Branef-' +
    scope +
    '-' +
    (from.value ? from.value + '-' + to.value : 'historico') +
    '.csv';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
function download() {
  const lines = [
    [
      'Chamado',
      'Título',
      'Protocolo',
      'Início JRC',
      'Encerramento JRC',
      'Abertura',
      'Entidade',
      'Categoria',
      'Atendente JRC',
      'Perfil',
      'Técnico GLPI',
      'Fila',
      'Status',
      'Solução',
      'Prazo',
      'SLA',
      'Dias',
      'Primeira resposta (min)',
      'CSAT',
      'Origem do CSAT',
      'NICO /100',
      'Sentimento GLPI',
      'Sentimento JRC',
      'Revisão',
      'NICO diálogo /100',
      'Revisão gerencial',
      'Versão dos critérios',
      'Mensagens de evidência',
      ...Object.values(criteria),
    ],
    ...filtered.value.map(x => [
      x.id,
      x.title,
      x.protocol,
      x.attendance_day,
      x.closed_day,
      x.day,
      x.entity,
      x.category,
      x.agent,
      x.profile,
      x.technician,
      x.queue,
      statuses[x.status],
      localDate(x.solved_at),
      localDate(x.deadline),
      sla(x),
      format(x.days),
      format(x.minutes),
      x.rating,
      labels.csatSource[x.csat_source],
      x.score,
      sentiments[x.sentiment],
      sentiments[x.chat],
      review(x),
      x.dialogueScore,
      reviewState(x),
      x.quality?.version,
      Object.values(x.quality?.criteria || {})
        .map(item => item.message_id)
        .filter(Boolean)
        .join(', '),
      ...Object.keys(criteria).map(key => x.quality?.criteria?.[key]?.points),
    ]),
  ];
  saveCsv(lines, 'chamados');
}
const summaryTitle = computed(
  () =>
    'Exportar resumo por ' +
    dimensions[dimension.value].replace(/^./, letter => letter.toLowerCase())
);
function downloadSummary() {
  const lines = [
    [
      dimensions[dimension.value],
      'Base do período',
      'De',
      'Até',
      'Chamados',
      'Com protocolo JRC',
      'Solucionados',
      'Resolução (%)',
      'SLA de solução (%)',
      'CSAT positivo (%)',
      'Respostas',
      'CSAT 1–2',
      'NICO GLPI /100',
      'NICO chat /100',
      'Diálogos pontuados',
      'CSAT baixo · diálogo excelente',
      'CSAT baixo · 5/5 critérios atendidos',
      'CSAT baixo · diálogo insuficiente',
      'Divergências',
    ],
    ...groups.value.map(r => [
      groupLabel(r.label),
      dateChoices[dateBasis.value],
      from.value,
      to.value,
      r.total,
      r.linked,
      r.solved,
      format(r.rate),
      format(r.sla),
      format(r.csat),
      r.answers,
      r.low,
      format(r.score),
      format(r.dialogueScore),
      r.reviewed,
      r.excellentLow,
      r.fullCriteria,
      r.insufficient,
      r.divergent,
    ]),
  ];
  saveCsv(lines, 'resumo-' + dimension.value);
}
</script>

<template>
  <section
    class="rounded-2xl border border-n-weak bg-n-solid-1 p-5 text-sm text-n-slate-12 shadow-sm"
  >
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-semibold">
          {{ labels.painelOperacionalBranef }}
        </h2>
        <p class="text-xs text-n-slate-11">
          {{ labels.chamadosPorDataDeAberturaNo }} {{ localDate(date) }}
          <span v-if="coverage">
            · {{ labels.coverage }} {{ coverage.indexed }} /
            {{ coverage.observed }}</span
          >
        </p>
      </div>
      <div class="flex flex-wrap items-center gap-3">
        <button
          :disabled="checkingAccess || state === 'loading' || state === 'error'"
          class="text-xs text-n-slate-11 hover:text-n-blue-11"
          @click="loadAccess"
        >
          {{ labels.access }}
        </button>
        <button
          class="font-medium text-n-blue-11"
          :disabled="state === 'loading' || !!busy"
          @click="load"
        >
          {{ labels.atualizarPainel }}
        </button>
        <button
          class="rounded-lg bg-n-brand px-3 py-2 text-white disabled:opacity-50"
          :disabled="!filtered.length || invalid"
          @click="download"
        >
          {{ labels.baixarCsv }}
        </button>
      </div>
    </div>
    <p v-if="state === 'loading'" role="status" class="py-4">
      {{ labels.carregandoChamados }}
    </p>
    <p
      v-else-if="['error', 'unavailable'].includes(state)"
      role="alert"
      class="py-4 text-n-ruby-11"
    >
      {{ labels.dadosIndisponiveisConfiraAPermissaoDe }}
    </p>
    <template v-else>
      <p
        v-if="beyondCollection"
        role="status"
        class="mt-3 flex items-start gap-2 rounded-lg border border-n-amber-6 bg-n-amber-2 px-3 py-2 text-xs text-n-amber-11"
      >
        <span class="i-lucide-clock-3 size-4 shrink-0" aria-hidden="true" />
        {{ labels.avisoColeta }}
      </p>
      <div
        v-if="accesses"
        class="mt-3 rounded-lg border border-n-weak p-3 text-xs"
      >
        <p v-if="accesses === 'error'" role="alert">{{ labels.accessError }}</p>
        <template v-else>
          <p class="mb-2 text-n-slate-11">{{ labels.accessNote }}</p>
          <details v-for="(ops, key) in accesses" :key="key" class="py-1">
            <summary class="cursor-pointer font-semibold">
              {{ labels[key] }} ({{ ops.length }})
            </summary>
            <div class="mt-2 flex flex-wrap gap-2">
              <span
                v-for="op in ops"
                :key="op"
                class="rounded bg-n-slate-2 px-2 py-1"
                >{{ op }}</span
              >
            </div>
          </details>
        </template>
      </div>
      <p
        v-if="state !== 'complete' || (missing && from)"
        class="mt-3 rounded bg-n-amber-2 p-2 text-n-amber-11"
      >
        <span v-if="state !== 'complete'">{{ labels.dadosParciais }}</span>
        <span v-if="missing"
          >{{ missing }} {{ labels.registrosSemDataDeAberturaFicaram }}</span
        >
      </p>
      <div
        class="mt-5 flex flex-wrap items-center gap-2"
        role="group"
        :aria-label="labels.period"
      >
        <button
          v-for="[key, label] in periods"
          :key="key"
          :aria-pressed="isPeriod(key)"
          class="rounded-lg px-3 py-2 text-xs font-medium"
          :class="
            isPeriod(key)
              ? 'bg-n-blue-3 text-n-blue-11'
              : 'bg-n-alpha-1 text-n-slate-11 hover:bg-n-alpha-2'
          "
          @click="setPeriod(key)"
        >
          {{ label }}
        </button>
        <button class="ml-auto px-2 py-2 text-n-blue-11" @click="resetFilters">
          {{ labels.reset }}
        </button>
      </div>
      <div class="mt-3 grid gap-3 sm:grid-cols-2 xl:grid-cols-6">
        <label
          >{{ labels.dateBasis
          }}<select
            v-model="dateBasis"
            name="branef-date-basis"
            class="mt-1 mb-0 w-full"
          >
            <option v-for="(title, key) in dateChoices" :value="key" :key="key">
              {{ title }}
            </option>
          </select></label
        >
        <label>
          {{ labels.de }}
          <input
            v-model="from"
            name="branef-opened-from"
            :max="to"
            type="date"
            class="mb-0 mt-1 w-full"
        /></label>
        <label>
          {{ labels.ate }}
          <input
            v-model="to"
            name="branef-opened-until"
            :min="from"
            type="date"
            class="mb-0 mt-1 w-full"
        /></label>
        <label class="sm:col-span-2">
          {{ labels.pesquisar }}
          <input
            v-model="filters.query"
            class="mb-0 mt-1 w-full"
            :placeholder="labels.searchHint"
            type="search"
        /></label>
        <label>
          {{ labels.agruparPor }}
          <select v-model="dimension" class="mb-0 mt-1 w-full">
            <option v-for="(label, key) in dimensions" :key="key" :value="key">
              {{ label }}
            </option>
          </select></label
        >
      </div>
      <div class="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
        <label
          v-for="(options, key) in filterOptions"
          v-show="expandedFilters || !secondary.includes(key)"
          :key="key"
          class="min-w-0"
        >
          {{ dimensions[key] || labels[key] }}
          <select
            v-model="filters[key]"
            :name="'branef-' + key"
            class="mb-0 mt-1 w-full"
          >
            <option value="">{{ labels.all }}</option>
            <option v-for="item in options" :key="item.key" :value="item.key">
              {{ item.label }}
            </option>
          </select>
        </label>
      </div>
      <div
        class="mt-2 flex flex-wrap items-center gap-3 text-xs text-n-blue-11"
      >
        <button
          class="inline-flex items-center gap-1 py-2 font-semibold"
          :aria-expanded="expandedFilters"
          @click="expandedFilters = !expandedFilters"
        >
          <span class="i-lucide-sliders-horizontal size-4" />{{
            labels.additional
          }}
          <span v-if="secondaryCount">({{ secondaryCount }})</span>
          <span
            class="i-lucide-chevron-down size-4"
            :class="{ 'rotate-180': expandedFilters }"
          />
        </button>
        <a
          :href="'/app/accounts/' + accountId + '/service-desk/reports'"
          target="_blank"
          rel="noopener noreferrer"
          class="sm:ml-auto hover:underline"
          >{{ labels.original }}</a
        >
        <a
          :href="'/app/accounts/' + accountId + '/service-desk/assignees'"
          target="_blank"
          rel="noopener noreferrer"
          class="hover:underline"
          >{{ labels.responsible }}</a
        >
        <a
          :href="'/app/accounts/' + accountId + '/service-desk/ticket-analysis'"
          target="_blank"
          rel="noopener noreferrer"
          class="hover:underline"
          >{{ labels.analysis }}</a
        >
      </div>
      <p v-if="invalid" class="py-4 text-n-ruby-11">
        {{ labels.confiraAsDatasDoPeriodo }}
      </p>
      <template v-else>
        <button
          v-if="subgroup"
          class="mt-3 rounded-full bg-n-blue-3 px-3 py-1 text-n-blue-11"
          @click="subgroup = ''"
        >
          {{ groupLabel(subgroup) }} {{ labels.removerFiltro }}
        </button>
        <div
          class="mt-1 flex flex-wrap items-center gap-2 rounded-xl bg-n-slate-2 p-3 text-xs"
        >
          <button
            class="rounded-lg bg-n-solid-1 px-3 py-2 font-medium text-n-blue-11"
            @click="
              tab = 'all';
              detailList?.focus();
            "
          >
            {{ labels.results }} ({{ report.total }})
          </button>
          <button
            class="rounded-lg bg-n-ruby-3 px-3 py-2 font-medium text-n-ruby-11"
            @click="
              tab = 'low';
              detailList?.focus();
            "
          >
            {{ labels.onlyLow }} ({{ report.low }})
          </button>
          <button
            class="rounded-lg bg-n-amber-3 px-3 py-2 font-medium text-n-amber-11"
            @click="
              tab = 'excellent';
              detailList?.focus();
            "
          >
            {{ labels.excellent }} ({{ report.excellentLow }})
          </button>
          <button
            class="rounded-lg bg-n-teal-3 px-3 py-2 font-medium text-n-teal-11"
            :aria-pressed="tab === 'full'"
            @click="
              tab = 'full';
              detailList?.focus();
            "
          >
            {{ labels.full }} ({{ report.fullCriteria }})
          </button>
          <span class="ml-auto font-medium"
            >{{ labels.nicoChat }} ·
            {{ format(report.dialogueScore, '/100') }} ({{
              report.reviewed
            }})</span
          >
        </div>
        <div class="mt-3 grid grid-cols-2 gap-3 xl:grid-cols-4">
          <div
            v-for="[label, value, color, caption] in tiles"
            :key="label"
            :class="color"
            class="rounded-xl px-4 py-3"
          >
            <p class="text-xs font-medium">{{ label }}</p>
            <strong class="block text-2xl">{{ value }}</strong
            ><span class="text-xs">{{ caption }}</span>
          </div>
        </div>
        <div
          class="mt-3 flex flex-wrap items-center gap-x-6 gap-y-2 rounded-lg border border-n-weak p-3 text-xs text-n-slate-11"
        >
          <span
            v-for="[label, value] in indicatorRows"
            :key="label"
            class="inline-flex items-center whitespace-nowrap"
          >
            {{ label }}
            <strong class="ml-1 text-n-slate-12">{{
              format(value)
            }}</strong></span
          >
        </div>
        <p
          v-if="dimension === 'technician'"
          class="mt-3 text-xs text-n-slate-11"
        >
          {{ labels.shared }}
        </p>
        <p
          v-if="report.previous && dateBasis === 'day'"
          class="my-2 text-xs text-n-slate-11"
        >
          {{ labels.outros }} {{ report.previous }}
          {{ labels.chamadosAnterioresAoPeriodoAindaEstao }}
        </p>
        <div class="mt-4 flex flex-wrap items-center justify-between gap-2">
          <h3 class="font-semibold">
            {{ dimensions[dimension] }} {{ labels.abertosEResolvidos }}
          </h3>
          <button
            class="ml-auto rounded-lg border border-n-blue-6 px-3 py-2 text-xs font-semibold text-n-blue-11 disabled:opacity-50"
            :disabled="!groups.length || !!batch"
            @click="downloadSummary"
          >
            {{ summaryTitle }}
          </button>
          <div v-if="groups.length > 6" class="flex gap-3">
            <button
              class="text-n-blue-11 disabled:opacity-40"
              :disabled="groupPage === 1"
              @click="groupPage--"
            >
              {{ labels.anterior }}
            </button>
            {{ groupPage }} / {{ Math.ceil(groups.length / 6) }}
            <button
              class="text-n-blue-11 disabled:opacity-40"
              :disabled="groupPage * 6 >= groups.length"
              @click="groupPage++"
            >
              {{ labels.proximo }}
            </button>
          </div>
        </div>
        <div class="mt-2 overflow-x-auto">
          <table class="w-full whitespace-nowrap text-left text-xs">
            <thead class="bg-n-slate-2">
              <tr>
                <th class="p-2">
                  {{
                    dimension === 'week' ? 'Semana de' : dimensions[dimension]
                  }}
                </th>
                <th>{{ labels.abertos }}</th>
                <th>{{ labels.resolvidos }}</th>
                <th>{{ labels.resolucao }}</th>
                <th>{{ labels.dias }}</th>
                <th>{{ labels.sla }}</th>
                <th>{{ labels.csat }}</th>
                <th>{{ labels.notas12 }}</th>
                <th>{{ labels.nicoGlpi }}</th>
                <th>{{ labels.nicoChat }}</th>
                <th>{{ labels.excellent }}</th>
                <th>{{ labels.fullColumn }}</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="row in groupRows"
                :key="row.label"
                class="border-b border-n-weak"
              >
                <td class="p-2">
                  <button
                    class="block max-w-xs whitespace-normal text-left font-medium text-n-blue-11"
                    @click="subgroup = row.label"
                  >
                    {{ groupLabel(row.label) }}
                  </button>
                  <div class="mt-1 h-2 w-40 rounded bg-n-slate-3">
                    <div
                      class="h-full rounded bg-n-blue-6"
                      :style="{ width: pctWidth(row.total, maxTotal) }"
                    >
                      <div
                        class="h-full rounded bg-n-teal-9"
                        :style="{ width: pctWidth(row.solved, row.total) }"
                      />
                    </div>
                  </div>
                </td>
                <td>{{ row.total }}</td>
                <td>{{ row.solved }}</td>
                <td>{{ pct(row.rate) }}</td>
                <td>{{ format(row.days) }}</td>
                <td>{{ pct(row.sla) }}</td>
                <td>{{ pct(row.csat) }}</td>
                <td>{{ row.low }}</td>
                <td>{{ format(row.score) }}</td>
                <td>{{ format(row.dialogueScore) }}</td>
                <td>{{ row.excellentLow }}</td>
                <td>{{ row.fullCriteria }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <div class="my-4 flex flex-wrap items-center justify-between gap-2">
          <h3 ref="detailList" tabindex="-1" class="font-semibold">
            {{ labels.chamadosEAvaliacoes }} {{ filtered.length }}
          </h3>
          <select
            v-model="tab"
            :aria-label="labels.filterLabel"
            class="mb-0 w-auto"
          >
            <option value="all">{{ labels.todosOsChamados }}</option>
            <option value="open">{{ labels.emCarteira }}</option>
            <option value="late">{{ labels.resolvidosAposOPrazo }}</option>
            <option value="answered">{{ labels.comCsat }}</option>
            <option value="low">{{ labels.notasBaixas1E2 }}</option>
            <option value="excellent">{{ labels.excellent }}</option>
            <option value="full">{{ labels.full }}</option>
            <option value="insufficient">
              {{ labels.insufficient }}
            </option>
            <option value="alert">{{ labels.divergencias }}</option>
          </select>
        </div>
        <div
          class="my-3 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-n-weak bg-n-slate-2 p-3"
        >
          <div class="min-w-0 flex-1 text-xs leading-5">
            <strong class="text-n-slate-12">{{ labels.customerScore }}</strong>
            <p class="text-n-slate-11">
              {{ labels.reviewInfo }}
              {{ labels.monthly }}
              <span v-if="!rubricEnabled">{{ labels.disabled }}</span>
            </p>
          </div>
          <button
            v-if="batch"
            :disabled="batch.cancelled"
            class="font-medium text-n-blue-11"
            @click="batch.cancelled = true"
          >
            {{ batch.done }} / {{ batch.total }} · {{ labels.cancel }}
          </button>
          <button
            v-else-if="lowToReview.length"
            :disabled="!!busy"
            class="rounded-lg bg-n-brand px-3 py-2 text-xs font-medium text-white"
            @click="reviewLow"
          >
            {{ labels.investigate }} ({{ lowToReview.length }})
          </button>
        </div>
        <p v-if="message" role="status" class="py-2 text-n-ruby-11">
          {{ message }}
        </p>
        <p v-if="!filtered.length" class="py-4 text-n-slate-11">
          {{ labels.nenhumChamadoParaOsFiltrosSelecionados }}
        </p>
        <div v-else class="overflow-x-auto">
          <table class="w-full min-w-[880px] text-left text-xs">
            <thead class="bg-n-slate-2">
              <tr>
                <th class="p-2">{{ labels.chamado }}</th>
                <th>{{ labels.entidadeECategoria }}</th>
                <th>{{ labels.atendenteETecnico }}</th>
                <th>{{ labels.statusEPrazo }}</th>
                <th>{{ labels.csat }}</th>
                <th>{{ labels.nicoGlpi }}</th>
                <th>{{ labels.revisao }}</th>
              </tr>
            </thead>
            <tbody>
              <template v-for="row in visible" :key="row.id">
                <tr class="border-b border-n-weak align-top">
                  <td class="p-2">
                    <strong>#{{ row.id }}</strong
                    ><br />{{ dayLabel(row.day) }}<br /><a
                      v-if="row.protocol"
                      class="text-n-blue-11"
                      :href="
                        '/app/accounts/' +
                        accountId +
                        '/inbox-view/conversation/' +
                        row.conversation
                      "
                      target="_blank"
                      rel="noopener noreferrer"
                      >{{ row.protocol }}</a
                    >
                  </td>
                  <td class="max-w-52 p-2">
                    <strong
                      v-if="row.title"
                      class="mb-1 block break-words font-medium"
                      >{{ row.title }}</strong
                    >
                    {{ row.entity }}<br /><span class="text-n-slate-11">{{
                      row.category
                    }}</span>
                  </td>
                  <td class="p-2">
                    <div>{{ labels.jrc }} {{ row.agent || '—' }}</div>
                    <div>{{ labels.glpi }} {{ row.technician || '—' }}</div>
                    {{ row.queue }}
                  </td>
                  <td class="p-2">
                    {{ statuses[row.status] }}<br /><strong
                      :class="
                        row.on_time === false
                          ? 'text-n-ruby-11'
                          : 'text-n-slate-11'
                      "
                      >{{ sla(row) }}</strong
                    ><br />{{ localDate(row.deadline) }}
                  </td>
                  <td
                    class="p-2 font-semibold"
                    :class="low(row) ? 'text-n-ruby-11' : ''"
                  >
                    {{ format(row.rating, '/5') }}
                    <small v-if="row.csat_source" class="block text-n-slate-11">
                      {{ labels.csatSource[row.csat_source] }}
                    </small>
                  </td>
                  <td class="p-2">
                    {{ format(row.score, '/100') }}<br />{{
                      sentiments[row.sentiment] || 'Sem análise'
                    }}
                  </td>
                  <td class="p-2">
                    <span
                      :class="
                        low(row) || review(row) === 'Divergência'
                          ? 'font-semibold text-n-ruby-11'
                          : ''
                      "
                      >{{ review(row) }}</span
                    >
                    <p
                      v-if="low(row)"
                      class="mt-1 text-xs"
                      :class="
                        fullCriteriaLow(row)
                          ? 'font-semibold text-n-teal-11'
                          : 'text-n-slate-11'
                      "
                    >
                      {{ reviewState(row) }}
                    </p>
                    <button
                      v-if="
                        row.rating &&
                        row.protocol &&
                        row.closed_day &&
                        !row.evidence
                      "
                      class="mt-1 block rounded border border-n-blue-6 px-2 py-1 text-n-blue-11"
                      :disabled="!!busy"
                      @click="analyze(row)"
                    >
                      {{
                        busy === row.id
                          ? 'Analisando…'
                          : 'Revisar chat com NICO'
                      }}
                    </button>
                  </td>
                </tr>
                <tr v-if="row.evidence">
                  <td colspan="7" class="bg-n-blue-2 p-3">
                    <strong>
                      {{ labels.dialogo }}
                      {{ sentiments[row.chat] || 'Inconclusivo' }} ·
                      {{ row.count }} {{ labels.mensagens }}
                    </strong>
                    <p
                      v-if="row.qualityScope === 'unverified_agent'"
                      class="my-1"
                    >
                      {{ labels.multiple }}
                    </p>
                    <p v-if="row.quality && row.dialogueScore == null">
                      {{ labels.noQuality }}
                    </p>
                    <details v-if="row.quality" class="my-2">
                      <summary
                        class="cursor-pointer font-semibold text-n-blue-11"
                      >
                        {{ labels.quality }} ·
                        {{ format(row.dialogueScore, '/100') }} ·
                        {{ format(row.quality.points) }} /
                        {{ row.quality.maximum }}
                      </summary>
                      <dl class="mt-2 grid gap-2 sm:grid-cols-2 lg:grid-cols-5">
                        <div
                          v-for="(item, key) in row.quality.criteria"
                          :key="key"
                          class="rounded-lg bg-n-solid-1 p-3"
                        >
                          <dt class="font-semibold">
                            {{ criteria[key] }} · {{ format(item.points) }} /
                            {{ item.maximum }}
                          </dt>
                          <dd class="mt-1 break-words">
                            {{ item.observation }}
                          </dd>
                          <dd
                            v-if="item.message_id"
                            class="mt-1 text-n-slate-11"
                          >
                            {{ labels.mensagem }}{{ item.message_id }}
                          </dd>
                        </div>
                      </dl>
                    </details>
                    <p v-for="item in row.evidence" :key="item.id">
                      {{ labels.mensagem }} {{ item.id }} ·
                      {{ item.observation }}
                    </p>
                  </td>
                </tr>
              </template>
            </tbody>
          </table>
        </div>
        <div v-if="filtered.length > 15" class="mt-3 flex justify-end gap-3">
          <button
            class="text-n-blue-11 disabled:opacity-40"
            :disabled="page === 1"
            @click="page--"
          >
            {{ labels.anterior }}
          </button>
          {{ page }} / {{ Math.ceil(filtered.length / 15) }}
          <button
            class="text-n-blue-11 disabled:opacity-40"
            :disabled="15 * page >= filtered.length"
            @click="page++"
          >
            {{ labels.proxima }}
          </button>
        </div>
        <details class="mt-4 text-xs leading-5 text-n-slate-11">
          <summary class="cursor-pointer font-semibold">
            {{ labels.criteriosEFontes }}
          </summary>
          <p>{{ labels.slaDeSolucaoComparaAData }}</p>
          <p>{{ labels.csatConsideraNotas4E5 }}</p>
          <p>{{ labels.nicoUsaAUltimaAnaliseEm }}</p>
          <p>{{ labels.haDivergenciaComNota1Ou }}</p>
        </details>
      </template>
    </template>
  </section>
</template>
