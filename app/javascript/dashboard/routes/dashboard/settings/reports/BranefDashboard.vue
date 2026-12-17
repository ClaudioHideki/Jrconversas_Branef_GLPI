<script setup>
import { ref, computed, onMounted, onBeforeUnmount, watch } from 'vue';
import { createServiceDeskGlpiClient } from 'dashboard/api/serviceDeskGlpi';
import {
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
  filterLabel: 'Filtrar detalhes',
  searchHint: 'Agente, chamado, protocolo, fila ou categoria',
  painelOperacionalBranef: 'Painel operacional · Branef',
  chamadosPorDataDeAberturaNo:
    'Chamados por data de abertura no GLPI · Situação na coleta de',
  atualizarPainel: 'Atualizar painel',
  baixarCsv: 'Baixar CSV',
  carregandoChamados: 'Carregando chamados…',
  dadosIndisponiveisConfiraAPermissaoDe:
    'Dados indisponíveis. Confira a permissão de relatórios e a última coleta no Service Desk.',
  dadosParciais: 'Dados parciais.',
  registrosSemDataDeAberturaFicaram:
    'registros sem data de abertura ficaram fora dos cálculos.',
  de: 'De',
  ate: 'Até',
  pesquisar: 'Pesquisar',
  agruparPor: 'Agrupar por',
  confiraAsDatasDoPeriodo: 'Confira as datas do período.',
  removerFiltro: '· Remover filtro ×',
  outros: 'Outros',
  chamadosAnterioresAoPeriodoAindaEstao:
    'chamados anteriores ao período ainda estão em carteira. A taxa considera somente os abertos no período.',
  abertosEResolvidos: '· abertos e resolvidos',
  anterior: 'Anterior',
  proximo: 'Próximo',
  abertos: 'Abertos',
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
    'NICO usa a última análise em lote deste administrador para a versão coletada do chamado. Compreensão 15, cordialidade 10, clareza 10, escrita 10 e encaminhamento 15. O total de 60 é convertido para 100.',
  haDivergenciaComNota1Ou:
    'Há divergência com nota 1 ou 2 e qualidade ≥ 80 ou diálogo positivo, ou nota 4 ou 5 e qualidade abaixo de 60 ou diálogo negativo. Revise o contexto antes de concluir. A revisão do chat considera até 100 mensagens públicas deste protocolo e vale nesta consulta.',
});
const timezone = 'America/Sao_Paulo';
const today = new Intl.DateTimeFormat('sv-SE', { timeZone: timezone }).format(
  new Date()
);
const from = ref(today.slice(0, 8) + '01');
const to = ref(today);
const query = ref('');
const dimension = ref('entity');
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
const dayLabel = day => day.split('-').reverse().join('/');
const groupLabel = label =>
  ['day', 'month', 'week'].includes(dimension.value) ? dayLabel(label) : label;
const normal = value =>
  String(value)
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
const invalid = computed(
  () => !from.value || !to.value || from.value > to.value
);
async function load() {
  state.value = 'loading';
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
    records.value = result.items
      .map(x => ({
        ...x,
        entity: sourcePath(names.get(Number(x.entity_id)) || x.entity),
        category: sourcePath(x.category),
        queue: sourcePath(x.queue),
        profile:
          { administrator: 'Administrador', agent: 'Atendente' }[x.profile] ||
          x.profile,
      }))
      .sort((a, b) => b.id - a.id);
    state.value = result.state;
    date.value = result.collected_at;
  } catch {
    state.value = 'error';
  }
}
onMounted(load);
onBeforeUnmount(() => controller.abort());
const missing = computed(() => records.value.filter(x => !x.day).length);
const searched = computed(() => {
  const q = normal(query.value.trim());
  return q
    ? records.value.filter(x =>
        normal(
          [
            '#' + x.id,
            x.agent,
            x.technician,
            x.protocol,
            x.queue,
            x.category,
            x.entity,
            x.profile,
          ].join(' ')
        ).includes(q)
      )
    : records.value;
});
const groups = computed(() =>
  groupBy(panel(searched.value, from.value, to.value).rows, dimension.value)
);
const groupRows = computed(() =>
  groups.value.slice((groupPage.value - 1) * 6, groupPage.value * 6)
);
const maxTotal = computed(() => Math.max(1, ...groups.value.map(x => x.total)));
const report = computed(() => {
  const selected = groups.value.find(x => x.label === subgroup.value);
  if (!selected) return panel(searched.value, from.value, to.value);
  const matching = searched.value.filter(
    x => (x[dimension.value] || 'Não identificado') === subgroup.value
  );
  return ['day', 'week', 'month'].includes(dimension.value)
    ? selected
    : panel(matching, from.value, to.value);
});
const tiles = computed(() => {
  const a = report.value;
  return [
    [
      'Abertos no período',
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
      format(a.days, ' dias'),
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
      a.answers + ' respostas · ' + a.low + ' notas baixas',
    ],
    [
      'Qualidade NICO',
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
    if (tab.value === 'alert') return review(row) === 'Divergência';
    if (tab.value === 'late') return row.on_time === false;
    if (tab.value === 'open') return row.status < 5;
    return true;
  })
);
const visible = computed(() =>
  filtered.value.slice((page.value - 1) * 15, page.value * 15)
);
watch([from, to, query, dimension, records], () => {
  subgroup.value = '';
  groupPage.value = 1;
});
watch([filtered, tab, subgroup], () => {
  page.value = 1;
});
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
function download() {
  const lines = [
    [
      'Chamado',
      'Protocolo',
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
      'NICO /100',
      'Sentimento GLPI',
      'Sentimento JRC',
      'Revisão',
    ],
    ...filtered.value.map(x => [
      x.id,
      x.protocol,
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
      x.score,
      sentiments[x.sentiment],
      sentiments[x.chat],
      review(x),
    ]),
  ];
  const url = URL.createObjectURL(
    new Blob(
      ['\uFEFF' + lines.map(line => line.map(csvCell).join(';')).join('\r\n')],
      { type: 'text/csv;charset=utf-8' }
    )
  );
  const link = document.createElement('a');
  link.href = url;
  link.download = 'Branef-' + from.value + '-' + to.value + '.csv';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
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
        </p>
      </div>
      <div class="flex items-center gap-3">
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
        v-if="state !== 'complete' || missing"
        class="mt-3 rounded bg-n-amber-2 p-2 text-n-amber-11"
      >
        {{ labels.dadosParciais }} {{ missing }}
        {{ labels.registrosSemDataDeAberturaFicaram }}
      </p>
      <div class="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-5">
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
            v-model="query"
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
        <div class="mt-4 grid grid-cols-2 gap-3 xl:grid-cols-4">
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
        <p
          v-if="!subgroup || !['day', 'week', 'month'].includes(dimension)"
          class="my-2 text-xs text-n-slate-11"
        >
          {{ labels.outros }} {{ report.previous }}
          {{ labels.chamadosAnterioresAoPeriodoAindaEstao }}
        </p>
        <div class="mt-4 flex flex-wrap items-center justify-between gap-2">
          <h3 class="font-semibold">
            {{ dimensions[dimension] }} {{ labels.abertosEResolvidos }}
          </h3>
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
                <th>{{ labels.nico }}</th>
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
              </tr>
            </tbody>
          </table>
        </div>
        <div class="my-4 flex flex-wrap items-center justify-between gap-2">
          <h3 class="font-semibold">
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
            <option value="alert">{{ labels.divergencias }}</option>
          </select>
        </div>
        <p v-if="message" role="alert" class="py-2 text-n-ruby-11">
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
                    <button
                      v-if="row.rating && !row.evidence"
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
