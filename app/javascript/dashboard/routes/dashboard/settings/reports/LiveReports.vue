<script setup>
import { computed, ref } from 'vue';
import { useBranefReports } from './useBranefReports';
import { normalizeReportText } from './branefMetrics';
import BranefDashboard from './BranefDashboard.vue';
import BranefBotReport from './BranefBotReport.vue';
import PerformanceDashboard from './components/performance/PerformanceDashboard.vue';

const { accountId, isBranefAdmin, view } = useBranefReports();
const search = ref('');
const area = ref('all');
const areas = {
  all: 'Todas as áreas',
  service: 'Atendimento',
  people: 'Pessoas',
  quality: 'Qualidade',
};

const TEXT = Object.freeze({
  search: 'Pesquisar relatórios',
  empty: 'Nenhum relatório encontrado para esta busca.',
  reset: 'Limpar busca',
  specialized: 'Relatórios especializados',
  specializedDescription: 'Selecione uma área ou pesquise por assunto.',
});

const reportModules = [
  {
    label: 'Tempo real',
    description: 'Conversas abertas e disponibilidade atual da operação.',
    icon: 'i-lucide-activity',
    color: 'bg-n-ruby-3 text-n-ruby-11',
    area: 'service',
    route: 'operational_live_reports',
  },
  {
    label: 'Equipe / Agentes',
    description: 'Selecione um agente e acompanhe o desempenho individual.',
    icon: 'i-lucide-users',
    color: 'bg-n-teal-3 text-n-teal-11',
    area: 'people',
    route: 'agent_reports_index',
  },
  {
    label: 'Conversas',
    description: 'Volume, respostas e resoluções com todos os filtros.',
    icon: 'i-lucide-messages-square',
    color: 'bg-n-blue-3 text-n-blue-11',
    area: 'service',
    route: 'conversation_reports',
  },
  {
    label: 'Caixas de entrada',
    description: 'Comparativo dos canais e caixas configuradas.',
    icon: 'i-lucide-inbox',
    color: 'bg-n-cyan-3 text-n-cyan-11',
    area: 'service',
    route: 'inbox_reports_index',
  },
  {
    label: 'Times',
    description: 'Resultados agrupados por equipe de atendimento.',
    icon: 'i-lucide-users-round',
    color: 'bg-n-violet-3 text-n-violet-11',
    area: 'people',
    route: 'team_reports_index',
  },
  {
    label: 'Etiquetas',
    description: 'Demanda e desempenho por categoria.',
    icon: 'i-lucide-tags',
    color: 'bg-n-amber-3 text-n-amber-11',
    area: 'quality',
    route: 'label_reports_index',
  },
  {
    label: 'CSAT',
    description: 'Avaliações e comentários dos clientes.',
    icon: 'i-lucide-star',
    color: 'bg-n-violet-3 text-n-violet-11',
    area: 'quality',
    route: 'csat_reports',
  },
  {
    label: 'SLA',
    description: 'Políticas, metas e violações de atendimento.',
    icon: 'i-lucide-shield-check',
    color: 'bg-n-ruby-3 text-n-ruby-11',
    area: 'quality',
    route: 'sla_reports',
  },
  {
    label: 'Robôs',
    description: 'Automação, resoluções e transferências.',
    icon: 'i-lucide-bot',
    color: 'bg-n-slate-3 text-n-slate-11',
    area: 'service',
    route: 'bot_reports',
  },
  {
    label: 'Telefonia',
    description: 'Histórico e indicadores reais das chamadas do ramal.',
    icon: 'i-lucide-phone-call',
    color: 'bg-n-teal-3 text-n-teal-11',
    area: 'service',
    route: 'ramal_index',
  },
];
const visibleModules = computed(() => {
  if (!isBranefAdmin.value) return reportModules;
  const query = normalizeReportText(search.value);
  return reportModules.filter(
    item =>
      (area.value === 'all' || area.value === item.area) &&
      normalizeReportText(
        [item.label, item.description, areas[item.area]].join(' ')
      ).includes(query)
  );
});
function resetSearch() {
  area.value = 'all';
  search.value = '';
}
</script>

<template>
  <BranefBotReport
    v-if="view === 'bot'"
    :key="accountId"
    :account-id="accountId"
  />
  <div v-else-if="view === 'tickets'" class="pt-5">
    <BranefDashboard :key="accountId" :account-id="accountId" />
  </div>
  <PerformanceDashboard v-else :key="accountId" scope="account">
    <section
      class="rounded-2xl border border-n-weak bg-n-solid-1 p-5 shadow-sm"
    >
      <div>
        <h2 class="text-lg font-semibold text-n-slate-12">
          {{ TEXT.specialized }}
        </h2>
        <p v-if="isBranefAdmin" class="mt-1 text-sm text-n-slate-11">
          {{ TEXT.specializedDescription }}
        </p>
      </div>
      <div v-if="isBranefAdmin" class="mt-4 flex flex-wrap items-center gap-2">
        <button
          v-for="(label, key) in areas"
          :key="key"
          class="rounded-lg px-3 py-2 text-sm font-medium"
          :class="
            area === key
              ? 'bg-n-blue-3 text-n-blue-11'
              : 'text-n-slate-11 hover:bg-n-alpha-2'
          "
          :aria-pressed="area === key"
          @click="area = key"
        >
          {{ label }}
        </button>
        <label class="min-w-0 flex-1 sm:ml-auto sm:max-w-xs">
          <input
            v-model="search"
            type="search"
            :aria-label="TEXT.search"
            :placeholder="TEXT.search"
            class="mb-0 w-full"
          />
        </label>
      </div>
      <p
        v-if="!visibleModules.length"
        role="status"
        class="mt-5 text-sm text-n-slate-11"
      >
        {{ TEXT.empty }}
        <button class="ml-2 font-medium text-n-blue-11" @click="resetSearch">
          {{ TEXT.reset }}
        </button>
      </p>
      <div class="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
        <RouterLink
          v-for="module in visibleModules"
          :key="module.route"
          :to="{ name: module.route }"
          class="group flex items-center gap-3 rounded-xl border border-n-weak bg-n-alpha-1 p-4 transition hover:-translate-y-0.5 hover:border-n-blue-6 hover:shadow-sm"
        >
          <span
            class="grid size-11 shrink-0 place-items-center rounded-xl"
            :class="module.color"
          >
            <span class="size-5" :class="module.icon" />
          </span>
          <span class="min-w-0 flex-1">
            <strong class="block text-sm text-n-slate-12">
              {{ module.label }}
            </strong>
            <span class="mt-1 block text-xs leading-5 text-n-slate-11">
              {{ module.description }}
            </span>
          </span>
          <span
            class="i-lucide-chevron-right size-4 text-n-slate-8 transition group-hover:translate-x-0.5 group-hover:text-n-brand"
          />
        </RouterLink>
      </div>
    </section>
  </PerformanceDashboard>
</template>
