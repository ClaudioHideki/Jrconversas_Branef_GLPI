<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { createServiceDeskGlpiClient } from 'dashboard/api/serviceDeskGlpi';
import labels from '../../../../i18n/locale/en/jrcGlpi.json';
import {
  csvCell,
  normalizeReportText,
  periodRange,
  sourcePath,
} from './branefMetrics';

const props = defineProps({ accountId: { type: Number, required: true } });
const t = labels.JRC_GLPI.botReport;
const zone = 'America/Sao_Paulo';
const day = new Intl.DateTimeFormat('sv-SE', { timeZone: zone });
const time = new Intl.DateTimeFormat('pt-BR', {
  timeZone: zone,
  dateStyle: 'short',
  timeStyle: 'short',
});
const showTime = value => (value ? time.format(new Date(value)) : t.missing);
const state = ref('loading');
const observed = ref('');
const entries = ref([]);
const start = ref('');
const end = ref('');
const term = ref('');
const status = ref('');
const stage = ref('');
const queue = ref('');
const collected = ref('');
const coverage = ref('');
const queueNames = row => {
  if (!row.ticket) return [t.queueNoTicket];
  if (row.queues?.length) return row.queues.map(sourcePath);
  if (!row.indexed && row.bot_assignment_verified) return [t.botQueue];
  if (row.indexed) return [t.queueMissing];
  return [coverage.value === 'complete' ? t.queueOutside : t.queueWaiting];
};
const queueName = row => queueNames(row).join(', ');
const queues = computed(() =>
  [...new Set(entries.value.flatMap(queueNames))].sort((a, b) =>
    a.localeCompare(b, 'pt-BR')
  )
);
const page = ref(1);
const size = 20;
const period = key => periodRange(key, day.format(new Date()));
function choosePeriod(key) {
  [start.value, end.value] = period(key);
}
function reset() {
  choosePeriod('all');
  term.value = '';
  stage.value = '';
  queue.value = '';
  status.value = '';
}
const controller = new AbortController();
let binding = null;
const api = createServiceDeskGlpiClient(() => binding);
async function load() {
  state.value = 'loading';
  entries.value = [];
  const { signal } = controller;
  try {
    const { data } = await api.get(props.accountId, 'context', {}, signal);
    if (!data.branef_workspace || !data.can_analyze_batch) throw Error();
    binding = data;
    const response = await api.get(
      props.accountId,
      'branef_dashboard',
      { view: 'bot' },
      signal
    );
    const { items, observed_at: at } = response.data;
    if (!at) throw Error();
    observed.value = at;
    coverage.value = response.data.state;
    collected.value = response.data.collected_at;
    entries.value = items
      .map(row => ({
        ...row,
        day: day.format(new Date(row.started_at)),
        lookup: normalizeReportText(
          [
            row.customer,
            row.protocol,
            row.ticket ? '#' + row.ticket : '',
            queueName(row),
          ].join(' ')
        ),
      }))
      .sort((a, b) => Date.parse(b.started_at) - Date.parse(a.started_at));
    if (!queues.value.includes(queue.value)) queue.value = '';
    state.value = 'done';
  } catch {
    state.value = 'error';
  }
}
onMounted(load);
onBeforeUnmount(() => controller.abort());
const invalid = computed(
  () => start.value && end.value && start.value > end.value
);
const filtered = computed(() => {
  const query = normalizeReportText(term.value);
  return entries.value.filter(
    row =>
      (!start.value || row.day >= start.value) &&
      (!end.value || row.day <= end.value) &&
      (!stage.value || row.stage === stage.value) &&
      (!queue.value || queueNames(row).includes(queue.value)) &&
      row.lookup.includes(query)
  );
});
const counts = computed(() => {
  const result = { all: filtered.value.length };
  filtered.value.forEach(({ outcome }) => {
    result[outcome] = (result[outcome] || 0) + 1;
  });
  return result;
});
const selected = computed(() =>
  status.value
    ? filtered.value.filter(row => row.outcome === status.value)
    : filtered.value
);
const unique = key =>
  new Set(selected.value.map(row => row[key]).filter(Boolean)).size;
const pages = computed(() =>
  Math.max(1, Math.ceil(selected.value.length / size))
);
const visible = computed(() =>
  selected.value.slice((page.value - 1) * size, page.value * size)
);
watch(selected, () => {
  page.value = 1;
});
const cards = [
  ['', t.all, 'i-lucide-messages-square', 'bg-n-blue-3 text-n-blue-11'],
  [
    'resolved',
    t.outcomes.resolved,
    'i-lucide-circle-check',
    'bg-n-teal-3 text-n-teal-11',
  ],
  [
    'waiting',
    t.outcomes.waiting,
    'i-lucide-clock',
    'bg-n-amber-3 text-n-amber-11',
  ],
  [
    'inactive',
    t.outcomes.inactive,
    'i-lucide-timer-off',
    'bg-n-ruby-3 text-n-ruby-11',
  ],
  [
    'human',
    t.outcomes.human,
    'i-lucide-users',
    'bg-n-violet-3 text-n-violet-11',
  ],
];
const tones = Object.fromEntries(cards.map(([key, , , color]) => [key, color]));
const field =
  'mt-1 w-full rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12';
const button =
  'inline-flex items-center justify-center gap-2 rounded-lg border border-n-weak px-3 py-2 text-sm font-medium hover:bg-n-alpha-2 disabled:opacity-50';
const base = computed(() => '/app/accounts/' + props.accountId);
function download() {
  const rows = [
    [
      t.when,
      t.customer,
      t.protocol,
      t.ticket,
      t.queue,
      t.verifiedAtClose,
      'Coleta GLPI',
      t.status,
      t.stage,
      t.deadline,
      t.closed,
    ],
    ...selected.value.map(row => [
      showTime(row.started_at),
      row.customer,
      row.protocol,
      row.ticket,
      queueName(row),
      row.bot_assignment_verified ? t.botQueue : '',
      showTime(collected.value),
      t.outcomes[row.outcome],
      t.stages[row.stage],
      showTime(row.deadline),
      showTime(row.closed_at),
    ]),
  ];
  const csv = rows.map(row => row.map(csvCell).join(';')).join('\r\n');
  const link = document.createElement('a');
  link.href = URL.createObjectURL(
    new Blob(['\uFEFF', csv], { type: 'text/csv;charset=utf-8' })
  );
  link.download = 'BRANEF-URA-' + day.format(new Date(observed.value)) + '.csv';
  link.click();
  URL.revokeObjectURL(link.href);
}
</script>

<template>
  <section class="space-y-4 pt-6 text-n-slate-12">
    <header class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">{{ t.title }}</h1>
        <p class="mt-1 text-sm text-n-slate-11">{{ t.subtitle }}</p>
      </div>
      <div class="flex gap-2">
        <button :class="button" :disabled="state === 'loading'" @click="load">
          <span class="i-lucide-refresh-cw size-4" />{{ t.refresh }}
        </button>
        <button
          :class="button"
          class="text-n-blue-11"
          :disabled="!selected.length"
          @click="download"
        >
          <span class="i-lucide-download size-4" />{{ t.export }}
        </button>
      </div>
    </header>
    <p v-if="state === 'loading'" role="status">{{ t.loading }}</p>
    <p
      v-else-if="state === 'error'"
      class="rounded-xl bg-n-ruby-3 p-4 text-n-ruby-11"
      role="alert"
    >
      {{ t.error }}
    </p>
    <template v-else>
      <div
        class="space-y-3 rounded-2xl border border-n-weak bg-n-solid-1 p-4 shadow-sm"
      >
        <div class="flex flex-wrap items-center gap-2">
          <button
            v-for="(label, key) in t.periods"
            :key="key"
            :class="button"
            :aria-pressed="start === period(key)[0] && end === period(key)[1]"
            class="aria-pressed:border-n-blue-6 aria-pressed:bg-n-blue-3 aria-pressed:text-n-blue-11"
            @click="choosePeriod(key)"
          >
            {{ label }}
          </button>
          <button
            class="ml-auto text-sm font-medium text-n-blue-11"
            @click="reset"
          >
            {{ t.reset }}
          </button>
        </div>
        <div
          class="grid gap-3 text-xs font-medium text-n-slate-11 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-6"
        >
          <label>
            <span>{{ t.from }}</span>
            <input v-model="start" type="date" name="bot-from" :class="field" />
          </label>
          <label>
            <span>{{ t.to }}</span>
            <input v-model="end" type="date" name="bot-to" :class="field" />
          </label>
          <label>
            <span>{{ t.stage }}</span>

            <select v-model="stage" name="bot-stage" :class="field">
              <option value="">{{ t.any }}</option>
              <option v-for="(label, key) in t.stages" :key="key" :value="key">
                {{ label }}
              </option>
            </select>
          </label>
          <label>
            <span>{{ t.status }}</span>

            <select v-model="status" name="bot-status" :class="field">
              <option value="">{{ t.any }}</option>
              <option
                v-for="(label, key) in t.outcomes"
                :key="key"
                :value="key"
              >
                {{ label + ' (' + (counts[key] || 0) + ')' }}
              </option>
            </select>
          </label>
          <label>
            <span>{{ t.queue }}</span>
            <select v-model="queue" name="bot-queue" :class="field">
              <option value="">{{ t.any }}</option>
              <option v-for="name in queues" :key="name" :value="name">
                {{ name }}
              </option>
            </select>
          </label>
          <label>
            <span>{{ t.search }}</span>
            <input
              v-model="term"
              type="search"
              name="bot-search"
              :class="field"
            />
          </label>
        </div>
        <p v-if="coverage && coverage !== 'complete'" role="status">
          {{ t.queueIncomplete }}
        </p>
        <p class="text-xs text-n-slate-11">
          {{ t.queueAsOf.replace('{time}', showTime(collected)) }}
          {{ t.queueHelp }}
        </p>
        <p v-if="invalid" role="alert" class="text-sm text-n-ruby-11">
          {{ t.invalid }}
        </p>
      </div>
      <div class="grid grid-cols-2 gap-3 lg:grid-cols-5">
        <button
          v-for="[key, label, icon, color] in cards"
          :key="key"
          :aria-pressed="status === key"
          class="rounded-2xl border bg-n-solid-1 p-4 text-left shadow-sm transition-colors hover:border-n-blue-7"
          :class="
            status === key
              ? 'border-n-blue-8 ring-1 ring-n-blue-7'
              : 'border-n-weak'
          "
          @click="status = status === key ? '' : key"
        >
          <span class="flex items-center gap-3">
            <span
              :class="color"
              class="flex size-9 items-center justify-center rounded-full"
            >
              <span :class="icon" class="size-5" />
            </span>
            <strong class="text-2xl tabular-nums">{{
              counts[key || 'all'] || 0
            }}</strong>
          </span>
          <span class="mt-2 block text-sm text-n-slate-11">{{ label }}</span>
        </button>
      </div>
      <p class="text-sm text-n-slate-11">{{ t.explain }}</p>
      <button
        v-if="counts.overdue"
        class="flex w-full flex-wrap items-center gap-2 rounded-xl bg-n-amber-3 p-3 text-left text-sm text-n-amber-11"
        @click="status = 'overdue'"
      >
        <strong>{{ counts.overdue }}</strong>
        <span>{{ t.notice }}</span>
        <span class="ml-auto font-semibold">{{ t.view }}</span>
      </button>
      <div
        class="overflow-hidden rounded-2xl border border-n-weak bg-n-solid-1 shadow-sm"
      >
        <div class="flex flex-wrap items-center justify-between gap-2 p-4">
          <h2 class="font-semibold">
            {{ t.details + ' (' + selected.length + ')' }}
          </h2>
          <p class="text-sm text-n-slate-11">
            {{
              [
                t.people,
                unique('contact_id'),
                t.tickets,
                unique('ticket'),
              ].join(' · ')
            }}
          </p>
        </div>
        <div v-if="selected.length" class="overflow-x-auto">
          <table class="w-full text-left text-sm">
            <thead class="bg-n-alpha-1 text-xs text-n-slate-11">
              <tr>
                <th
                  v-for="heading in [
                    t.customer,
                    t.when,
                    t.status,
                    t.stage,
                    t.deadline,
                    t.closed,
                    t.ticket,
                    'Fila GLPI',
                  ]"
                  :key="heading"
                  scope="col"
                  class="px-4 py-3"
                >
                  {{ heading }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="row in visible"
                :key="row.protocol"
                class="border-t border-n-weak hover:bg-n-alpha-1"
              >
                <td class="max-w-52 px-4 py-3">
                  <span class="block truncate font-medium">{{
                    row.customer || t.missing
                  }}</span>
                  <a
                    class="whitespace-nowrap text-xs text-n-blue-11 hover:underline"
                    :href="
                      base + '/inbox-view/conversation/' + row.conversation
                    "
                  >
                    {{ row.protocol }}
                  </a>
                </td>
                <td class="px-4 py-3 tabular-nums">
                  {{ showTime(row.started_at) }}
                </td>
                <td class="px-4 py-3">
                  <span
                    class="inline-block rounded-lg px-2 py-1 text-xs font-medium"
                    :class="
                      tones[row.outcome] || 'bg-n-alpha-2 text-n-slate-11'
                    "
                  >
                    {{ t.outcomes[row.outcome] }}
                  </span>
                </td>
                <td class="px-4 py-3">{{ t.stages[row.stage] }}</td>
                <td class="px-4 py-3 tabular-nums">
                  {{ showTime(row.deadline) }}
                </td>
                <td class="px-4 py-3 tabular-nums">
                  {{ showTime(row.closed_at) }}
                </td>
                <td class="px-4 py-3">
                  <a
                    v-if="row.ticket"
                    class="font-medium text-n-blue-11 hover:underline"
                    :href="
                      base + '/service-desk/tickets?search=' + row.protocol
                    "
                  >
                    {{ '#' + row.ticket }}
                  </a>
                  <span v-else>{{ t.missing }}</span>
                </td>
                <td class="px-4 py-3">
                  {{ queueName(row) }}
                  <small
                    v-if="!row.indexed && row.bot_assignment_verified"
                    class="block text-n-slate-11"
                  >
                    {{ t.verifiedAtClose }}
                  </small>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-else class="p-10 text-center text-n-slate-11">{{ t.empty }}</p>
        <footer
          class="flex flex-wrap items-center justify-between gap-2 border-t border-n-weak p-4 text-xs text-n-slate-11"
        >
          <span>{{ t.asOf + ' ' + showTime(observed) + ' · ' + t.zone }}</span>
          <div v-if="pages > 1" class="flex items-center gap-3">
            <button :class="button" :disabled="page <= 1" @click="page--">
              {{ t.previous }}
            </button>
            {{ page + ' / ' + pages }}
            <button :class="button" :disabled="page >= pages" @click="page++">
              {{ t.next }}
            </button>
          </div>
        </footer>
      </div>
    </template>
  </section>
</template>
