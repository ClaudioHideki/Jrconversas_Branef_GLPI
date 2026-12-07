<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { useI18n } from 'vue-i18n';
import {
  format,
  subDays,
  startOfMonth,
  endOfMonth,
  subMonths,
  parseISO,
} from 'date-fns';
import API from 'dashboard/api/telephonyReports';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import BarChart from 'shared/components/charts/BarChart.vue';

const { t } = useI18n();
const route = useRoute();
const router = useRouter();
const label = key => t(`TELEPHONY_REPORTS.${key}`);
const configuration = ref(null);
const result = ref(null);
const reportId = ref(null);
const error = ref('');
const loading = ref(false);
const exporting = ref(false);
const preset = ref('week');
const from = ref('');
const to = ref('');
const selectedExtensions = ref([]);
const filters = ref({
  search: '',
  direction: '',
  status: '',
  hangup_reason: '',
  department: '',
  order: 'newest',
});
const appliedFilters = ref({});
const page = ref(1);
const activeTab = ref('SUMMARY');
const selectedCall = ref(null);
const detailDialog = ref(null);
const openDetails = call => {
  selectedCall.value = call;
  detailDialog.value.open();
};
let timer;
let generation = 0;
let resultRequest = 0;
const busy = computed(
  () => loading.value || ['queued', 'running'].includes(result.value?.state)
);
const ready = computed(() =>
  ['complete', 'partial'].includes(result.value?.state)
);
const summary = computed(() => result.value?.summary || {});
const coverage = computed(() => result.value?.coverage || []);
const people = computed(() =>
  coverage.value
    .map(entry => ({
      ...entry,
      metrics: summary.value.by_extension?.[entry.extension] || {},
    }))
    .sort((a, b) => (b.metrics.total || 0) - (a.metrics.total || 0))
);
const departments = computed(() => [
  ...new Set(
    (configuration.value?.extensions || [])
      .map(e => e.department)
      .filter(Boolean)
  ),
]);
const pages = computed(() =>
  Math.max(1, Math.ceil((result.value?.count || 0) / 25))
);
const coverageText = computed(() =>
  t('TELEPHONY_REPORTS.COVERAGE_SUMMARY', {
    count: coverage.value.length,
    empty: coverage.value.filter(e => e.state === 'complete' && e.count === 0)
      .length,
    failed: coverage.value.filter(e => e.state === 'failed').length,
  })
);
const params = () => ({
  ...appliedFilters.value,
  page: page.value,
  per_page: 25,
});
const display = value =>
  value === null || value === undefined ? '—' : String(value);
const seconds = value => {
  if (value === null || value === undefined) return '—';
  const rounded = Math.round(value);
  return `${Math.floor(rounded / 60)}m ${rounded % 60}s`;
};
const dateTime = value =>
  value
    ? new Date(value).toLocaleString('pt-BR', {
        timeZone: configuration.value?.timezone || 'UTC',
      })
    : '—';
const detailFields = computed(() => {
  const call = selectedCall.value;
  if (!call) return [];
  return [
    ['NAME', `${call.name} · ${call.extension}`],
    ['DATE', dateTime(call.started_at)],
    ['CALLER', `${call.caller || '—'} ${call.caller_name || ''}`],
    ['CALLEE', `${call.callee || '—'} ${call.callee_name || ''}`],
    ['DIRECTION', label(`DIRECTIONS.${call.direction}`)],
    ['ORIGINAL_STATUS', call.status_original],
    ['DURATION', seconds(call.total_duration_seconds)],
    ['TALK', seconds(call.talk_duration_seconds)],
    ['DELAY', seconds(call.answer_delay_seconds)],
    [
      'HANGUP',
      ['CALLER', 'CALLEE'].includes(call.hangup_by)
        ? label(call.hangup_by)
        : call.hangup_by,
    ],
    ['REASON', call.hangup_reason],
  ];
});
const metrics = computed(() => [
  {
    key: 'total',
    color: 'bg-n-blue-2 text-n-blue-12',
    value: display(summary.value.total),
  },
  {
    key: 'answered',
    color: 'bg-n-teal-2 text-n-teal-12',
    value: display(summary.value.answered),
  },
  {
    key: 'unanswered',
    color: 'bg-n-ruby-2 text-n-ruby-12',
    value: display(summary.value.unanswered),
  },
  {
    key: 'answer_rate',
    color: 'bg-n-violet-2 text-n-violet-12',
    value:
      summary.value.answer_rate == null ? '—' : `${summary.value.answer_rate}%`,
    help: t('TELEPHONY_REPORTS.RATE_BASE', { count: summary.value.total || 0 }),
  },
  {
    key: 'inbound_answer_rate',
    color: 'bg-n-blue-2 text-n-blue-12',
    value:
      summary.value.inbound_answer_rate == null
        ? '—'
        : `${summary.value.inbound_answer_rate}%`,
    help: t('TELEPHONY_REPORTS.RECEIVED_BASE', {
      count: summary.value.inbound || 0,
    }),
  },
  {
    key: 'tma_seconds',
    color: 'bg-n-teal-2 text-n-teal-12',
    value: seconds(summary.value.tma_seconds),
    help: t('TELEPHONY_REPORTS.TMA_BASE', {
      count: summary.value.tma_count || 0,
    }),
  },
  {
    key: 'talk_seconds',
    color: 'bg-n-violet-2 text-n-violet-12',
    value: summary.value.talk_count ? seconds(summary.value.talk_seconds) : '—',
  },
  {
    key: 'average_answer_delay_seconds',
    color: 'bg-n-amber-2 text-n-amber-12',
    value: seconds(summary.value.average_answer_delay_seconds),
    help: t('TELEPHONY_REPORTS.DELAY_BASE', {
      count: summary.value.answer_delay_count || 0,
    }),
  },
]);
const chart = (group, key = 'total', translate = false) => ({
  labels: Object.keys(summary.value[group] || {}).map(k =>
    translate ? label(`STATUSES.${k}`) : k
  ),
  datasets: [
    {
      label: label('RECORDS'),
      data: Object.values(summary.value[group] || {}).map(v =>
        typeof v === 'object' ? v[key] : v
      ),
      backgroundColor: '#0693E3',
      borderRadius: 5,
    },
  ],
});

const choosePeriod = () => {
  const today = parseISO(
    configuration.value?.today || format(new Date(), 'yyyy-MM-dd')
  );
  let start = today;
  let end = today;
  if (preset.value === 'yesterday') {
    start = subDays(today, 1);
    end = start;
  }
  if (preset.value === 'week') start = subDays(today, 6);
  if (preset.value === 'month30') start = subDays(today, 29);
  if (preset.value === 'month') start = startOfMonth(today);
  if (preset.value === 'previous') {
    start = startOfMonth(subMonths(today, 1));
    end = endOfMonth(start);
  }
  if (preset.value !== 'custom') {
    from.value = format(start, 'yyyy-MM-dd');
    to.value = format(end, 'yyyy-MM-dd');
  }
};

const loadResult = async () => {
  clearTimeout(timer);
  const current = generation;
  resultRequest += 1;
  const request = resultRequest;
  try {
    const { data } = await API.result(reportId.value, params());
    if (current !== generation || request !== resultRequest) return;
    result.value = data;
    if (['queued', 'running'].includes(data.state))
      timer = setTimeout(loadResult, 5000);
  } catch {
    if (current === generation && request === resultRequest)
      error.value = label('ERROR');
  }
};

const consult = async () => {
  const days =
    (Date.parse(`${to.value}T00:00:00Z`) -
      Date.parse(`${from.value}T00:00:00Z`)) /
    86400000;
  if (!Number.isFinite(days) || days < 0 || days >= 31) {
    error.value = label('INVALID_PERIOD');
    return;
  }
  loading.value = true;
  error.value = '';
  const current = generation;
  try {
    const { data } = await API.create({
      start_date: from.value,
      end_date: to.value,
      extensions: selectedExtensions.value,
    });
    if (current !== generation) return;
    reportId.value = data.id;
    appliedFilters.value = {
      ...filters.value,
      extensions: [...selectedExtensions.value],
    };
    page.value = 1;
    await router.replace({ query: { ...route.query, report: data.id } });
    await loadResult();
  } catch (e) {
    if (current === generation)
      error.value = label(
        e.response?.data?.error === 'query_in_progress' ? 'BUSY' : 'ERROR'
      );
  } finally {
    if (current === generation) loading.value = false;
  }
};

const applyFilters = () => {
  page.value = 1;
  appliedFilters.value = {
    ...filters.value,
    extensions: [...selectedExtensions.value],
  };
  if (reportId.value) loadResult();
};
const changePage = delta => {
  page.value += delta;
  loadResult();
};

const download = async (fileType, print = false) => {
  const current = generation;
  const popup = print ? window.open('', '_blank') : null;
  exporting.value = true;
  try {
    const { data } = await API.export(reportId.value, params(), fileType);
    if (current !== generation) {
      popup?.close();
      return;
    }
    const url = URL.createObjectURL(data);
    if (print && popup) {
      popup.onload = () => {
        popup.focus();
        popup.print();
      };
      popup.location.href = url;
    } else {
      const anchor = document.createElement('a');
      anchor.href = url;
      anchor.download = `telefonia-${result.value.selection.start_date}-${result.value.selection.end_date}.${fileType}`;
      anchor.click();
    }
    setTimeout(() => URL.revokeObjectURL(url), 60000);
  } catch {
    popup?.close();
    if (current === generation) error.value = label('ERROR');
  } finally {
    if (current === generation) exporting.value = false;
  }
};

watch(
  () => route.params.accountId,
  async () => {
    generation += 1;
    const current = generation;
    clearTimeout(timer);
    configuration.value = null;
    result.value = null;
    selectedCall.value = null;
    selectedExtensions.value = [];
    appliedFilters.value = {};
    detailDialog.value?.close();
    reportId.value = null;
    loading.value = false;
    error.value = '';
    try {
      const { data } = await API.configuration();
      if (current !== generation) return;
      configuration.value = data;
      preset.value =
        { 1: 'today', 30: 'month30' }[data.default_period_days] || 'week';
      choosePeriod();
      if (/^\d+$/.test(String(route.query.report || ''))) {
        reportId.value = Number(route.query.report);
        await loadResult();
        if (result.value?.selection) {
          from.value = result.value.selection.start_date;
          to.value = result.value.selection.end_date;
          selectedExtensions.value = [...result.value.selection.extensions];
          preset.value = 'custom';
        }
      }
    } catch {
      if (current === generation) error.value = label('CONFIGURATION_ERROR');
    }
  },
  { immediate: true }
);
onBeforeUnmount(() => {
  generation += 1;
  clearTimeout(timer);
});
</script>

<template>
  <main class="py-5 text-n-slate-12">
    <header class="mb-5 flex flex-wrap items-start justify-between gap-4">
      <div>
        <h1 class="m-0 text-2xl font-semibold">{{ label('TITLE') }}</h1>
        <p class="mb-0 mt-2 text-sm text-n-slate-11">
          {{ label('DESCRIPTION') }}
        </p>
      </div>
      <div v-if="ready" class="flex flex-wrap gap-2">
        <Button
          :label="label('EXCEL')"
          icon="i-lucide-download"
          :disabled="exporting"
          @click="download('xlsx')"
        />
        <Button
          :label="label('CSV')"
          variant="outline"
          :disabled="exporting"
          @click="download('csv')"
        />
        <Button
          :label="label('HTML')"
          variant="outline"
          :disabled="exporting"
          @click="download('html')"
        />
        <Button
          :label="label('PRINT')"
          variant="outline"
          :disabled="exporting"
          @click="download('html', true)"
        />
      </div>
    </header>
    <div
      v-if="error"
      role="alert"
      class="mb-4 rounded-xl border border-n-ruby-6 bg-n-ruby-2 p-4 text-n-ruby-12"
    >
      {{ error }}
    </div>
    <form
      v-if="configuration"
      class="rounded-xl border border-n-weak bg-n-solid-1 p-4 shadow-sm"
      @submit.prevent="consult"
    >
      <div class="flex flex-wrap items-end gap-3">
        <label class="min-w-40 flex-1 text-sm"
          >{{ label('PERIOD') }}
          <select
            v-model="preset"
            class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
            @change="choosePeriod"
          >
            <option
              v-for="key in [
                'today',
                'yesterday',
                'week',
                'month30',
                'month',
                'previous',
                'custom',
              ]"
              :key="key"
              :value="key"
            >
              {{ label(`PRESETS.${key}`) }}
            </option>
          </select>
        </label>
        <label class="text-sm"
          >{{ label('FROM')
          }}<input
            v-model="from"
            type="date"
            required
            class="mt-1 block rounded-lg border border-n-weak bg-n-background p-2"
            @input="preset = 'custom'"
        /></label>
        <label class="text-sm"
          >{{ label('TO')
          }}<input
            v-model="to"
            type="date"
            required
            class="mt-1 block rounded-lg border border-n-weak bg-n-background p-2"
            @input="preset = 'custom'"
        /></label>
        <Button
          type="submit"
          :label="label('CONSULT')"
          icon="i-lucide-search"
          :disabled="busy"
          :is-loading="busy"
        />
      </div>
      <details class="mt-3 border-t border-n-weak pt-3">
        <summary class="cursor-pointer text-sm font-semibold text-n-brand">
          {{ label('FILTERS') }} · {{ label('EXTENSIONS') }}
        </summary>
        <div class="mt-3 grid gap-3 md:grid-cols-3">
          <label class="text-sm md:col-span-2"
            >{{ label('SEARCH')
            }}<input
              v-model="filters.search"
              type="search"
              maxlength="160"
              class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
          /></label>
          <label class="text-sm"
            >{{ label('DEPARTMENT')
            }}<select
              v-model="filters.department"
              class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
            >
              <option value="">{{ label('ALL') }}</option>
              <option v-for="d in departments" :key="d" :value="d">
                {{ d }}
              </option>
            </select></label
          >
          <label class="text-sm"
            >{{ label('DIRECTION')
            }}<select
              v-model="filters.direction"
              class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
            >
              <option value="">{{ label('ALL') }}</option>
              <option
                v-for="d in ['inbound', 'outbound', 'local', 'unknown']"
                :key="d"
                :value="d"
              >
                {{ label(`DIRECTIONS.${d}`) }}
              </option>
            </select></label
          >
          <label class="text-sm"
            >{{ label('STATUS')
            }}<select
              v-model="filters.status"
              class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
            >
              <option value="">{{ label('ALL') }}</option>
              <option
                v-for="s in [
                  'answered',
                  'unanswered',
                  'busy',
                  'cancelled',
                  'failed',
                  'unknown',
                ]"
                :key="s"
                :value="s"
              >
                {{ label(`STATUSES.${s}`) }}
              </option>
            </select></label
          >
          <label class="text-sm"
            >{{ label('REASON')
            }}<input
              v-model="filters.hangup_reason"
              class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
          /></label>
        </div>
        <label class="mt-3 block max-w-xs text-sm"
          >{{ label('ORDER')
          }}<select
            v-model="filters.order"
            class="mt-1 w-full rounded-lg border border-n-weak bg-n-background p-2"
          >
            <option
              v-for="key in [
                'newest',
                'oldest',
                'duration',
                'name',
                'extension',
              ]"
              :key="key"
              :value="key"
            >
              {{ label(`ORDERS.${key}`) }}
            </option>
          </select></label
        >
        <fieldset class="mt-3">
          <legend class="text-sm font-medium">{{ label('EXTENSIONS') }}</legend>
          <div class="mt-2 grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
            <label
              v-for="entry in configuration.extensions"
              :key="entry.extension"
              class="flex items-center gap-2 rounded-lg border border-n-weak p-2 text-sm"
            >
              <input
                v-model="selectedExtensions"
                type="checkbox"
                :value="entry.extension"
              />{{ entry.extension }} · {{ entry.name }}
            </label>
          </div>
        </fieldset>
        <Button
          type="button"
          class="mt-3"
          :label="label('APPLY')"
          variant="outline"
          :disabled="!reportId"
          @click="applyFilters"
        />
      </details>
    </form>
    <p v-if="configuration" class="mt-2 text-xs text-n-slate-11">
      {{ t('TELEPHONY_REPORTS.TIMEZONE', { zone: configuration.timezone }) }} ·
      {{ label('LIMITS') }}
    </p>
    <div
      v-if="busy"
      role="status"
      class="my-4 rounded-xl bg-n-blue-2 p-5 text-n-blue-12"
    >
      {{
        t('TELEPHONY_REPORTS.PENDING', {
          done: coverage.length,
          total:
            result?.selection?.extensions?.length ||
            configuration?.extensions?.length ||
            0,
        })
      }}
    </div>
    <div
      v-else-if="result?.state === 'failed'"
      role="alert"
      class="my-4 rounded-xl bg-n-ruby-2 p-4 text-n-ruby-12"
    >
      {{ label('FAILED') }}
      <span v-if="result.error">({{ result.error }})</span>
    </div>
    <p v-else-if="!result" class="py-16 text-center text-n-slate-11">
      {{ label('EMPTY') }}
    </p>
    <template v-if="ready">
      <div
        v-if="result.state === 'partial'"
        role="alert"
        class="mb-4 rounded-xl bg-n-amber-2 p-4 text-n-amber-12"
      >
        {{ label('PARTIAL') }}
      </div>
      <div
        class="my-4 flex flex-wrap justify-between gap-2 text-sm text-n-slate-11"
      >
        <span
          >{{ result.selection.start_date }} — {{ result.selection.end_date }} ·
          {{ coverageText }}</span
        ><span>{{
          t('TELEPHONY_REPORTS.UPDATED', { date: dateTime(result.fetched_at) })
        }}</span>
      </div>
      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <article
          v-for="metric in metrics"
          :key="metric.key"
          class="rounded-xl border border-n-weak p-4 shadow-sm"
          :class="metric.color"
        >
          <h2 class="m-0 text-sm font-medium">
            {{ label(`METRICS.${metric.key}`) }}
          </h2>
          <strong class="mt-3 block text-3xl">{{ metric.value }}</strong>
          <p v-if="metric.help" class="mb-0 mt-2 text-xs">{{ metric.help }}</p>
        </article>
      </div>
      <nav
        class="my-5 flex gap-2 border-b border-n-weak pb-3"
        :aria-label="label('TITLE')"
      >
        <Button
          v-for="tab in ['SUMMARY', 'PEOPLE', 'DETAIL']"
          :key="tab"
          :label="label(tab)"
          :variant="activeTab === tab ? 'solid' : 'outline'"
          @click="activeTab = tab"
        />
      </nav>
      <div v-if="activeTab === 'SUMMARY'" class="grid gap-4 md:grid-cols-2">
        <section
          v-for="group in [
            { key: 'by_day', title: 'DAILY' },
            { key: 'by_hour', title: 'HOURLY' },
            { key: 'statuses', title: 'RESULTS' },
            { key: 'reasons', title: 'REASONS' },
          ]"
          :key="group.key"
          class="rounded-xl border border-n-weak bg-n-solid-1 p-4"
        >
          <h2 class="mb-4 text-base font-semibold">{{ label(group.title) }}</h2>
          <div v-if="Object.keys(summary[group.key] || {}).length" class="h-60">
            <BarChart
              :collection="chart(group.key, 'total', group.key === 'statuses')"
            />
          </div>
          <p v-else class="text-sm text-n-slate-11">{{ label('NO_DATA') }}</p>
        </section>
      </div>
      <div
        v-if="activeTab === 'PEOPLE'"
        class="overflow-auto rounded-xl border border-n-weak bg-n-solid-1"
      >
        <table class="w-full text-left text-sm">
          <thead class="bg-n-blue-2">
            <tr>
              <th
                v-for="key in [
                  'NAME',
                  'RECORDS',
                  'METRICS.answered',
                  'METRICS.answer_rate',
                  'METRICS.tma_seconds',
                  'TALK',
                  'QUERY_STATUS',
                ]"
                :key="key"
                class="p-3"
              >
                {{ label(key) }}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="entry in people"
              :key="entry.extension"
              class="border-t border-n-weak"
            >
              <td class="p-3">
                <strong>{{ entry.name }}</strong
                ><br />{{ entry.extension
                }}<span v-if="entry.department"> · {{ entry.department }}</span>
              </td>
              <td class="p-3">
                {{
                  entry.state === 'failed'
                    ? '—'
                    : summary.by_extension[entry.extension]?.total || 0
                }}
              </td>
              <td class="p-3">
                {{
                  entry.state === 'failed' ? '—' : entry.metrics.answered || 0
                }}
              </td>
              <td class="p-3">
                {{
                  entry.metrics.answer_rate == null
                    ? '—'
                    : `${entry.metrics.answer_rate}%`
                }}
              </td>
              <td class="p-3">{{ seconds(entry.metrics.tma_seconds) }}</td>
              <td class="p-3">
                {{
                  summary.by_extension[entry.extension]?.talk_count
                    ? seconds(
                        summary.by_extension[entry.extension].talk_seconds
                      )
                    : '—'
                }}
              </td>
              <td
                class="p-3"
                :class="
                  entry.state === 'failed' ? 'text-n-ruby-11' : 'text-n-teal-11'
                "
              >
                {{ label(entry.state === 'failed' ? 'FAIL' : 'OK') }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <div
        v-if="activeTab === 'DETAIL'"
        class="overflow-auto rounded-xl border border-n-weak bg-n-solid-1"
      >
        <table class="w-full text-left text-sm">
          <thead class="bg-n-blue-2">
            <tr>
              <th
                v-for="key in [
                  'DATE',
                  'NAME',
                  'PARTIES',
                  'DIRECTION',
                  'STATUS',
                  'DURATION',
                  'TALK',
                  'DELAY',
                ]"
                :key="key"
                class="whitespace-nowrap p-3"
              >
                {{ label(key) }}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="(call, index) in result.calls"
              :key="`${call.extension}-${call.id}-${index}`"
              class="border-t border-n-weak hover:bg-n-blue-2"
            >
              <td class="whitespace-nowrap p-3">
                <button
                  class="text-left text-n-brand underline"
                  @click="openDetails(call)"
                >
                  {{ dateTime(call.started_at) }}
                </button>
              </td>
              <td class="p-3">
                {{ call.name }}<br /><span class="text-n-slate-11">{{
                  call.extension
                }}</span>
              </td>
              <td class="p-3">
                {{ `${call.caller || '—'} → ${call.callee || '—'}` }}
              </td>
              <td class="p-3">{{ label(`DIRECTIONS.${call.direction}`) }}</td>
              <td class="p-3">
                <span
                  class="whitespace-nowrap rounded-full px-2 py-1 text-xs font-semibold"
                  :class="
                    call.status === 'answered'
                      ? 'bg-n-teal-2 text-n-teal-12'
                      : 'bg-n-amber-2 text-n-amber-12'
                  "
                  >{{ label(`STATUSES.${call.status}`) }}</span
                >
              </td>
              <td class="p-3">{{ seconds(call.total_duration_seconds) }}</td>
              <td class="p-3">{{ seconds(call.talk_duration_seconds) }}</td>
              <td class="p-3">{{ seconds(call.answer_delay_seconds) }}</td>
            </tr>
          </tbody>
        </table>
        <p v-if="!result.calls.length" class="p-6 text-center text-n-slate-11">
          {{ label('NO_DATA') }}
        </p>
        <div
          class="flex items-center justify-end gap-3 border-t border-n-weak p-3"
        >
          <span>{{
            t('TELEPHONY_REPORTS.COUNT', { count: result.count })
          }}</span
          ><Button
            :label="label('PREVIOUS')"
            variant="outline"
            :disabled="page <= 1"
            @click="changePage(-1)"
          /><span>{{
            t('TELEPHONY_REPORTS.PAGE', { page, total: pages })
          }}</span
          ><Button
            :label="label('NEXT')"
            variant="outline"
            :disabled="page >= pages"
            @click="changePage(1)"
          />
        </div>
      </div>
      <details
        class="mt-4 rounded-xl border border-n-weak bg-n-solid-1 p-4 text-sm"
      >
        <summary class="cursor-pointer font-medium">{{ coverageText }}</summary>
        <p class="mt-3 text-n-slate-11">
          {{ label('UNIQUE_NOTICE') }} {{ label('PROVIDER_NOTICE') }}
        </p>
        <p class="text-n-slate-11">{{ label('NUMBER_NOTICE') }}</p>
        <ul class="m-0 list-none p-0">
          <li
            v-for="entry in coverage"
            :key="entry.extension"
            class="border-t border-n-weak py-2"
          >
            {{ entry.extension }} · {{ entry.name }} —
            {{
              entry.state === 'failed'
                ? `${label('FAIL')} (${entry.error})`
                : t('TELEPHONY_REPORTS.COUNT', { count: entry.count })
            }}
          </li>
        </ul>
      </details>
    </template>
    <Dialog
      ref="detailDialog"
      :title="label('CALL_DETAIL')"
      :use-form="false"
      :show-confirm-button="false"
      :show-cancel-button="false"
      show-close-button
      width="2xl"
      @close="selectedCall = null"
    >
      <dl class="mt-4 grid grid-cols-2 gap-3 text-sm">
        <template v-for="[key, value] in detailFields" :key="key">
          <dt class="break-words text-n-slate-11">{{ label(key) }}</dt>
          <dd class="m-0 break-words">{{ display(value) }}</dd>
        </template>
      </dl>
    </Dialog>
  </main>
</template>
