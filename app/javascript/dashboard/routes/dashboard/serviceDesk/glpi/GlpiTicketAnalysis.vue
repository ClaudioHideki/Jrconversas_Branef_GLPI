<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import { serviceDeskRouteName } from '../routeDefinitions';
import {
  analysisReportHtml,
  analysisReportCsv,
  countAnalysisResults,
} from './ticketAnalysisReport';
import Button from 'dashboard/components-next/button/Button.vue';
import Pagination from 'dashboard/components-next/pagination/PaginationFooter.vue';
import GlpiFilters from './GlpiFilters.vue';
import GlpiCoverage from './GlpiCoverage.vue';
import ServiceDeskDialog from '../components/ServiceDeskDialog.vue';
import GlpiBadge from './GlpiBadge.vue';
import GlpiAnalysisRows from './GlpiAnalysisRows.vue';
import GlpiSentimentBatch from './GlpiSentimentBatch.vue';
import GlpiTicketSentiment from './GlpiTicketSentiment.vue';
import { analysisPeriod } from './analysisPeriod';
import { plainText, selectedFilters } from './presentation';

const props = defineProps({
  glpi: { type: Object, required: true },
  initialFilters: { type: Object, default: () => ({}) },
});
const emit = defineEmits(['filters']);
const { t } = useI18n();
const router = useRouter();
const list = computed(() => props.glpi.state.data.analysisTickets);
const selection = ref(new Map());
const reportOpen = ref(false);
const selectedOnPage = computed(
  () =>
    list.value?.items.filter(ticket => selection.value.has(String(ticket.id)))
      .length || 0
);
const reports = ref([]);
const batch = ref(false);
const processed = computed(() => reports.value.length);
const batchTotal = ref(0);
const stopRequested = ref(false);
let disposed = false;
let scopeGeneration = 0;
const reportRows = computed(() =>
  [...reports.value].sort((a, b) => Number(a.ticket_id) - Number(b.ticket_id))
);
const complete = computed(
  () =>
    !batch.value &&
    batchTotal.value > 0 &&
    reports.value.length === batchTotal.value
);
const reportCounts = computed(() => countAnalysisResults(reportRows.value));
const selectedId = ref(null);
const selected = computed(() =>
  reports.value.find(row => String(row.ticket_id) === String(selectedId.value))
);
const resetReport = () => {
  scopeGeneration += 1;
  props.glpi.discard('sentimentSelection');
  batch.value = false;
  batchTotal.value = 0;
  reports.value = [];
  selectedId.value = null;
  reportOpen.value = false;
};
const clearSelection = () => {
  selection.value.clear();
  resetReport();
};
const toggleTicket = (ticket, checked) => {
  if (batch.value) return;
  if (batchTotal.value) resetReport();
  if (checked) selection.value.set(String(ticket.id), ticket);
  else selection.value.delete(String(ticket.id));
};
const togglePage = checked =>
  list.value?.items.forEach(ticket => toggleTicket(ticket, checked));
const open = ticket =>
  router.push({
    name: serviceDeskRouteName('detail'),
    params: {
      accountId: props.glpi.session.accountId.value,
      ticketId: ticket.id,
    },
  });
const analyzeSelection = async () => {
  if (batch.value || !selection.value.size) return;
  const tickets = Array.from(selection.value.values());
  reports.value = [];
  selectedId.value = tickets.length === 1 ? tickets[0].id : null;
  reportOpen.value = true;
  batch.value = true;
  stopRequested.value = false;
  const epoch = scopeGeneration;
  batchTotal.value = tickets.length;
  try {
    for (let index = 0; index < tickets.length; index += 1) {
      if (disposed || stopRequested.value || epoch !== scopeGeneration) break;
      const ticket = tickets[index];
      // One request at a time keeps the account's analysis capacity available.
      // eslint-disable-next-line no-await-in-loop
      const data = await props.glpi.run(
        'sentimentSelection',
        (account, signal) =>
          props.glpi.API.analyzeSentiment(
            account,
            String(ticket.id),
            { scope: 'ticket' },
            signal
          )
      );
      if (disposed || epoch !== scopeGeneration) break;
      const result = data?.analysis;
      const matched =
        String(result?.ticket_id) === String(ticket.id) &&
        ['analyzed', 'no_public_text', 'failed'].includes(result.status);
      reports.value.push({
        ticket_id: ticket.id,
        title: plainText(ticket.title),
        ...(matched
          ? result
          : {
              status: 'failed',
              error:
                props.glpi.state.errors.sentimentSelection?.code ||
                'unavailable',
            }),
      });
      props.glpi.discard('sentimentSelection');
    }
  } finally {
    if (epoch === scopeGeneration) batch.value = false;
  }
};
const download = format => {
  if (!complete.value) return;
  const html = format === 'html';
  const url = URL.createObjectURL(
    new Blob(
      [
        html
          ? analysisReportHtml(reportRows.value)
          : analysisReportCsv(reportRows.value),
      ],
      { type: html ? 'text/html;charset=utf-8' : 'text/csv;charset=utf-8' }
    )
  );
  const link = document.createElement('a');
  link.href = url;
  link.download = `analise-chamados-glpi.${format}`;
  link.click();
  URL.revokeObjectURL(url);
};
const filters = ref(selectedFilters(props.initialFilters));
const page = ref(1);
const pending = computed(() => props.glpi.state.loading.analysisTickets);
const period = computed(() =>
  analysisPeriod(filters.value.from, filters.value.to)
);
const invalid = computed(
  () => !!(filters.value.from || filters.value.to) && !period.value
);
const batchFilters = computed(() => {
  const { from, to, ...rest } = filters.value;
  return { ...rest, ...(period.value || {}) };
});
const load = () => {
  props.glpi.discard('analysisTickets');
  if (invalid.value) return;
  const { from, to, ...rest } = filters.value;
  props.glpi.read(
    'analysisTickets',
    period.value ? 'sentiment/candidates' : 'tickets',
    {
      ...rest,
      ...(period.value || {}),
      page: page.value,
      per_page: 25,
    }
  );
};
const apply = values => {
  clearSelection();
  filters.value = values;
  page.value = 1;
  emit('filters', values);
  load();
};
watch(
  () => props.initialFilters,
  query => {
    const next = selectedFilters(query);
    if (JSON.stringify(next) !== JSON.stringify(filters.value)) {
      clearSelection();
      filters.value = next;
      page.value = 1;
      load();
    }
  },
  { deep: true }
);
watch(() => props.glpi.state.context, clearSelection);
load();
onBeforeUnmount(() => {
  disposed = true;
  stopRequested.value = true;
  props.glpi.discard('analysisTickets');
  props.glpi.discard('sentimentSelection');
});
</script>

<template>
  <section
    class="grid min-w-0 gap-4"
    data-testid="glpi-ticket-analysis"
  >
    <GlpiFilters
      :entities="glpi.state.context.entities"
      :busy="pending || batch"
      :initial-filters="filters"
      analysis-period
      @apply="apply"
    />
    <p
      v-if="invalid"
      role="alert"
      class="text-sm text-n-ruby-11"
    >
      {{ t('JRC_GLPI.sentiment.invalid_period') }}
    </p>
    <p
      v-if="pending"
      role="status"
    >
      {{ t('JRC_GLPI.loading') }}
    </p>
    <div
      class="sticky top-0 z-[2] flex flex-wrap items-center justify-between gap-2 rounded-xl border border-n-strong bg-n-solid-2 px-4 py-3 shadow-sm"
    >
      <h3 class="text-base font-semibold text-n-slate-12">
        {{
          list?.meta.total == null
            ? t('JRC_GLPI.visual.unavailable_total')
            : t('JRC_GLPI.visible_total', { count: list.meta.total })
        }}
      </h3>
      <div class="flex flex-wrap gap-2">
        <Button
          v-if="batchTotal"
          :label="
            t('JRC_GLPI.analysis.view_report', { count: reportRows.length })
          "
          variant="outline"
          @click="reportOpen = true"
        />
        <Button
          icon="i-lucide-chart-no-axes-column"
          :label="
            selection.size
              ? t('JRC_GLPI.analysis.analyze_selected', {
                  count: selection.size,
                })
              : t('JRC_GLPI.analysis.analyze_action')
          "
          :disabled="batch || !selection.size || pending"
          @click="analyzeSelection"
        />
      </div>
    </div>
    <GlpiSentimentBatch
      v-if="glpi.state.context.can_analyze_batch"
      :glpi="glpi"
      :filters="batchFilters"
      :total="list?.meta.total ?? null"
      :disabled="pending || invalid || list?.coverage?.state !== 'complete'"
      @open="open"
    />
    <template v-if="list">
      <GlpiCoverage
        :coverage="list.coverage"
        :observed-at="list.observed_at || ''"
      />
      <div
        class="min-w-0 overflow-x-auto rounded-xl border border-n-weak bg-n-solid-2"
      >
        <table class="w-full text-left text-sm">
          <thead class="bg-n-slate-3 text-n-slate-12">
            <tr>
              <th class="p-3">
                <input
                  type="checkbox"
                  :aria-label="t('JRC_GLPI.analysis.select_page')"
                  :disabled="batch"
                  :checked="
                    !!list.items.length && selectedOnPage === list.items.length
                  "
                  :indeterminate="
                    selectedOnPage > 0 && selectedOnPage < list.items.length
                  "
                  @change="togglePage($event.target.checked)"
                />
              </th>
              <th
                v-for="field in ['id', 'title', 'entity', 'status', 'priority']"
                :key="field"
                class="p-3"
              >
                {{ t(`JRC_GLPI.${field}`) }}
              </th>
              <th class="p-3">{{ t('JRC_GLPI.analysis.actions') }}</th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="ticket in list.items"
              :key="ticket.id"
              class="border-t border-n-weak hover:bg-n-blue-2"
              :class="{ 'bg-n-blue-2': selection.has(String(ticket.id)) }"
            >
              <td class="p-3">
                <input
                  :checked="selection.has(String(ticket.id))"
                  @change="toggleTicket(ticket, $event.target.checked)"
                  type="checkbox"
                  :value="ticket.id"
                  :aria-label="
                    t('JRC_GLPI.analysis.select_number', { id: ticket.id })
                  "
                  :disabled="batch"
                />
              </td>
              <td class="p-3 font-semibold text-n-blue-11">#{{ ticket.id }}</td>
              <td class="p-3">{{ plainText(ticket.title) }}</td>
              <td class="p-3">
                {{
                  plainText(
                    ticket.entity ||
                      glpi.state.context.entities?.find(
                        entity =>
                          String(entity.id) === String(ticket.entities_id)
                      )?.name
                  )
                }}
              </td>
              <td class="p-3">
                <GlpiBadge
                  kind="status"
                  :value="ticket.status"
                />
              </td>
              <td class="p-3">
                <GlpiBadge
                  kind="priority"
                  :value="ticket.priority"
                />
              </td>
              <td class="p-3">
                <Button
                  :label="t('JRC_GLPI.analysis.open')"
                  variant="ghost"
                  @click="open(ticket)"
                />
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p v-if="!list.items.length && list.meta.total != null">
        {{ t('JRC_GLPI.empty') }}
      </p>
      <Pagination
        v-if="list.meta.total"
        :current-page="page"
        :total-items="list.meta.total"
        :items-per-page="25"
        @update:current-page="
          page = $event;
          load();
        "
      />
    </template>
    <ServiceDeskDialog
      wide
      :open="reportOpen"
      :title="t('JRC_GLPI.analysis.report_heading')"
      @close="reportOpen = false"
    >
      <div
        class="grid min-w-0 gap-4"
        data-testid="analysis-report-list"
      >
        <div class="flex flex-wrap items-center justify-between gap-3">
          <div
            class="flex flex-wrap gap-2 text-sm font-semibold"
            role="status"
          >
            <span class="rounded-lg bg-n-blue-3 px-3 py-2 text-n-blue-11">
              {{
                t('JRC_GLPI.analysis.progress', {
                  done: processed,
                  total: batchTotal,
                })
              }}
            </span>
            <span
              v-if="reportCounts.analyzed"
              class="rounded-lg bg-n-teal-3 px-3 py-2 text-n-teal-11"
            >
              {{
                t('JRC_GLPI.analysis.result_count', {
                  count: reportCounts.analyzed,
                })
              }}
            </span>
            <span
              v-if="reportCounts.empty"
              class="rounded-lg bg-n-amber-3 px-3 py-2 text-n-amber-11"
            >
              {{
                t('JRC_GLPI.analysis.empty_count', {
                  count: reportCounts.empty,
                })
              }}
            </span>
            <span
              v-if="reportCounts.failed"
              class="rounded-lg bg-n-ruby-3 px-3 py-2 text-n-ruby-11"
            >
              {{
                t('JRC_GLPI.analysis.failed_count', {
                  count: reportCounts.failed,
                })
              }}
            </span>
          </div>
          <div class="flex flex-wrap gap-2">
            <Button
              v-if="batch"
              :label="t('JRC_GLPI.analysis.stop')"
              :disabled="stopRequested"
              variant="outline"
              @click="stopRequested = true"
            />
            <Button
              :label="t('JRC_GLPI.analysis.download')"
              :disabled="!complete"
              @click="download('html')"
            />
            <Button
              :label="t('JRC_GLPI.analysis.export_csv')"
              :disabled="!complete"
              variant="outline"
              @click="download('csv')"
            />
          </div>
        </div>
        <progress
          v-if="batch"
          :value="processed"
          :max="batchTotal"
          :aria-label="t('JRC_GLPI.analysis.batch_progress')"
          class="h-2 w-full accent-n-blue-9"
        />
        <p
          v-if="stopRequested && !batch && !complete"
          role="status"
          class="text-sm text-n-amber-11"
        >
          {{ t('JRC_GLPI.analysis.selection_stopped') }}
        </p>
        <GlpiAnalysisRows
          v-if="reportRows.length"
          :rows="reportRows"
          :selected-id="selectedId"
          @details="selectedId = $event.ticket_id"
          @open="open"
        />
        <section
          v-if="selected?.report"
          :key="selected.ticket_id"
          class="grid gap-2"
          data-testid="selected-analysis-ticket"
        >
          <h3 class="font-semibold text-n-slate-12">
            #{{ selected.ticket_id }} · {{ selected.title }}
          </h3>
          <GlpiTicketSentiment
            :glpi="glpi"
            :ticket-id="selected.ticket_id"
            :saved-analysis="selected"
            read-only
          />
        </section>
      </div>
    </ServiceDeskDialog>
  </section>
</template>
