<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import { canRead, canonicalId } from '../helpers/access';
import { analysisPeriod } from './analysisPeriod';
import {
  analysisReportHtml,
  classificationLabels,
  criterionLabels,
  responseScore,
} from './ticketAnalysisReport';
import { formatGlpiDate } from './presentation';

const props = defineProps({
  readOnly: { type: Boolean, default: false },
  wholeTicket: { type: Boolean, default: true },
  savedAnalysis: { type: Object, default: null },
  initialFrom: { type: String, default: '' },
  initialThrough: { type: String, default: '' },
  glpi: { type: Object, required: true },
  ticketId: { type: [String, Number], required: true },
});
const emit = defineEmits(['completed']);
const { t } = useI18n();
const from = ref(props.initialFrom);
const through = ref(props.initialThrough);
const key = computed(() => `sentiment:${canonicalId(props.ticketId)}`);
const permitted = computed(() =>
  canRead(props.glpi.session.state.context, 'reports')
);
const pending = computed(() => props.glpi.state.loading[key.value] === true);
const analysis = computed(() => {
  const value = props.readOnly
    ? props.savedAnalysis
    : props.glpi.state.data[key.value]?.analysis || props.savedAnalysis;
  return canonicalId(value?.ticket_id) === canonicalId(props.ticketId)
    ? value
    : null;
});
const report = computed(() => analysis.value?.report);
const rubric = computed(() => analysis.value?.quality_rubric);
const assignmentLabel = (ids, name, emptyLabel) => {
  if (!Array.isArray(ids)) return t('JRC_GLPI.sentiment.unavailable');
  if (!ids.length) return t(`JRC_GLPI.sentiment.${emptyLabel}`);
  const numbers = ids.join(', ');
  return typeof name === 'string' && name.trim()
    ? `${name} (${numbers})`
    : numbers;
};
const authorLabel = record => {
  if (!record.author_id) return t('JRC_GLPI.sentiment.author_unknown');
  const id = t('JRC_GLPI.sentiment.author_id', { id: record.author_id });
  return record.author_name ? `${record.author_name} (${id})` : id;
};
const score = computed(() =>
  responseScore(analysis.value || {}) == null
    ? t('JRC_GLPI.sentiment.not_evaluated')
    : t('JRC_GLPI.sentiment.score_value', {
        score: responseScore(analysis.value || {}),
      })
);
const sections = ['summary', 'quality', 'audit', 'evidence'];
const section = ref('summary');
watch(analysis, () => {
  section.value = 'summary';
});
const error = computed(
  () => !props.readOnly && props.glpi.state.errors[key.value]
);
const period = computed(() =>
  props.wholeTicket
    ? { scope: 'ticket' }
    : analysisPeriod(from.value, through.value)
);
watch(analysis, value => {
  if (value) emit('completed', value);
});
const analyze = () => {
  if (!permitted.value || !period.value || pending.value || analysis.value)
    return;
  const id = canonicalId(props.ticketId);
  if (!id) return;
  props.glpi.run(key.value, (account, signal) =>
    props.glpi.API.analyzeSentiment(account, id, period.value, signal)
  );
};
watch([from, through], () => props.glpi.discard(key.value), { flush: 'sync' });
watch(key, (_value, previous) => {
  props.glpi.discard(previous);
  from.value = '';
  through.value = '';
});
onBeforeUnmount(() => {
  if (!props.readOnly) props.glpi.discard(key.value);
});
const download = () => {
  if (!permitted.value || !analysis.value) return;
  const url = URL.createObjectURL(
    new Blob([analysisReportHtml([analysis.value])], {
      type: 'text/html;charset=utf-8',
    })
  );
  const link = document.createElement('a');
  link.href = url;
  link.download = `glpi-${canonicalId(props.ticketId)}-sentimento.html`;
  link.click();
  URL.revokeObjectURL(url);
};
const time = value => formatGlpiDate(value, analysis.value?.period?.timezone);
const ticketDates = computed(() => {
  const metadata = analysis.value?.ticket_metadata || {};
  return [
    ['date', t('JRC_GLPI.opened_at')],
    ['date_mod', t('JRC_GLPI.fields.date_mod')],
    ['time_to_own', t('JRC_GLPI.sentiment.assignment_deadline')],
    ['time_to_resolve', t('JRC_GLPI.solution_deadline')],
    ['solvedate', t('JRC_GLPI.sentiment.solved_at')],
    ['closedate', t('JRC_GLPI.sentiment.closed_at')],
  ]
    .filter(([field]) => metadata[field])
    .map(([field, title]) => [title, time(metadata[field])]);
});
</script>

<template>
  <section
    v-if="permitted"
    class="grid gap-3 rounded-xl border border-n-strong bg-n-solid-2 p-4"
    data-testid="glpi-ticket-sentiment"
  >
    <h3
      v-if="!readOnly && !report"
      class="font-semibold"
    >
      {{ t('JRC_GLPI.sentiment.heading') }}
    </h3>
    <form
      v-if="!readOnly && (!wholeTicket || !analysis)"
      class="flex flex-wrap items-end gap-3"
      @submit.prevent="analyze"
    >
      <label
        v-if="!wholeTicket"
        class="grid gap-1 text-sm"
      >
        {{ t('JRC_GLPI.sentiment.from') }}
        <input
          v-model="from"
          type="date"
          :disabled="pending"
          required
          class="rounded-lg border border-n-weak bg-n-background p-2"
        />
      </label>
      <label
        v-if="!wholeTicket"
        class="grid gap-1 text-sm"
      >
        {{ t('JRC_GLPI.sentiment.through') }}
        <input
          v-model="through"
          type="date"
          :disabled="pending"
          required
          class="rounded-lg border border-n-weak bg-n-background p-2"
        />
      </label>
      <Button
        type="submit"
        :label="
          t(
            pending
              ? 'JRC_GLPI.sentiment.pending'
              : 'JRC_GLPI.sentiment.analyze'
          )
        "
        :disabled="pending || !period || !!analysis"
      />
    </form>
    <p
      v-if="!wholeTicket && from && through && !period"
      role="alert"
      class="text-sm text-n-ruby-11"
    >
      {{ t('JRC_GLPI.sentiment.invalid_period') }}
    </p>
    <p
      v-if="error"
      role="alert"
      class="text-sm text-n-ruby-11"
    >
      {{ t('JRC_GLPI.sentiment.failed') }}
      {{ t('JRC_GLPI.source_code', { code: error.code }) }}
    </p>
    <p
      v-if="analysis?.status === 'no_public_text'"
      role="status"
    >
      {{ t('JRC_GLPI.sentiment.no_text') }}
    </p>
    <article
      v-if="report"
      class="grid gap-3"
      data-testid="glpi-sentiment-result"
    >
      <div class="flex flex-wrap items-center justify-between gap-3">
        <h4 class="font-semibold">
          {{ t('JRC_GLPI.sentiment.result_title', { id: ticketId }) }}
        </h4>
        <Button
          v-if="!readOnly"
          :label="t('JRC_GLPI.sentiment.download')"
          variant="outline"
          @click="download"
        />
      </div>
      <nav
        class="flex flex-wrap gap-2 border-b border-n-weak pb-3"
        :aria-label="t('JRC_GLPI.sentiment.result_sections')"
      >
        <button
          v-for="item in sections"
          :key="item"
          type="button"
          :aria-pressed="section === item"
          :class="
            section === item
              ? 'bg-n-blue-9 text-white shadow-sm'
              : 'border border-n-strong bg-n-solid-2 text-n-slate-12 hover:bg-n-blue-2'
          "
          class="min-h-10 rounded-lg px-3 py-2 text-sm font-medium focus-visible:outline focus-visible:outline-2"
          @click="section = item"
        >
          {{ t(`JRC_GLPI.sentiment.sections.${item}`) }}
        </button>
      </nav>
      <div
        v-show="section === 'summary'"
        class="grid gap-3"
      >
        <dl class="grid gap-2 text-sm sm:grid-cols-3">
          <div class="grid content-start gap-1 rounded-xl bg-n-blue-2 p-3">
            <dt>{{ t('JRC_GLPI.sentiment.customer') }}</dt>
            <dd class="font-semibold">
              {{ t(`JRC_GLPI.sentiment.labels.${report.customer_sentiment}`) }}
            </dd>
          </div>
          <div
            class="grid content-start gap-1 rounded-xl bg-n-teal-2 p-3 text-n-teal-11"
          >
            <dt>{{ t('JRC_GLPI.sentiment.operator') }}</dt>
            <dd class="font-semibold">
              {{ t(`JRC_GLPI.sentiment.labels.${report.agent_sentiment}`) }}
            </dd>
          </div>
          <div
            class="grid content-start gap-1 rounded-xl bg-n-violet-2 p-3 text-n-violet-11"
          >
            <dt>{{ t('JRC_GLPI.sentiment.score') }}</dt>
            <dd class="font-semibold">{{ score }}</dd>
          </div>
        </dl>
        <p class="whitespace-pre-wrap text-sm">{{ report.summary }}</p>
        <dl
          v-if="ticketDates.length"
          class="grid gap-2 text-sm sm:grid-cols-3"
        >
          <div
            v-for="[title, value] in ticketDates"
            :key="title"
          >
            <dt class="text-n-slate-11">{{ title }}</dt>
            <dd>{{ value }}</dd>
          </div>
        </dl>
      </div>
      <div
        v-show="section === 'quality'"
        class="grid gap-3"
      >
        <p
          v-if="!rubric"
          class="text-sm"
        >
          {{ t('JRC_GLPI.sentiment.score_basis') }}
        </p>
        <div
          v-else
          class="grid gap-2"
        >
          <p
            v-if="rubric.points != null"
            class="font-semibold"
          >
            {{
              t('JRC_GLPI.sentiment.rubric_points', {
                points: rubric.points,
                maximum: rubric.maximum,
                classification: classificationLabels[rubric.classification],
              })
            }}
          </p>
          <ul class="grid gap-2 sm:grid-cols-2">
            <li
              v-for="(label, key) in criterionLabels"
              :key="key"
              class="rounded-lg border border-n-weak p-3 text-sm"
            >
              <p class="font-semibold">{{ label }}</p>
              <p v-if="rubric.criteria[key].points != null">
                {{ rubric.criteria[key].points }}/{{
                  rubric.criteria[key].maximum
                }}
                · {{ rubric.criteria[key].message_id }}
              </p>
              <p v-else>{{ t('JRC_GLPI.sentiment.not_evaluated') }}</p>
              <p>{{ rubric.criteria[key].observation }}</p>
            </li>
          </ul>
        </div>
        <dl class="grid gap-2 text-sm sm:grid-cols-2">
          <dt>{{ t('JRC_GLPI.sentiment.score') }}</dt>
          <dd class="font-semibold">{{ score }}</dd>
          <dt>{{ t('JRC_GLPI.sentiment.period') }}</dt>
          <dd>
            {{ time(analysis.period.from) }} —
            {{ time(analysis.period.to_exclusive) }} ({{
              analysis.period.timezone
            }})
          </dd>
        </dl>
        <p
          v-if="analysis.period.partial"
          class="text-sm text-n-amber-11"
        >
          {{ t('JRC_GLPI.sentiment.partial') }}
        </p>
        <p class="whitespace-pre-wrap text-sm">{{ report.limitations }}</p>
      </div>
      <div
        v-show="section === 'audit'"
        class="grid gap-3 sm:grid-cols-2"
      >
        <div
          v-for="field in ['risks', 'recommendations']"
          :key="field"
          class="grid content-start gap-2 rounded-xl border border-n-weak p-3"
        >
          <h4 class="text-sm font-semibold">
            {{ t(`JRC_GLPI.sentiment.${field}`) }}
          </h4>
          <ul
            v-if="report[field].length"
            class="list-disc space-y-2 pl-5 text-sm"
          >
            <li
              v-for="(value, index) in report[field]"
              :key="index"
            >
              {{ value }}
            </li>
          </ul>
          <p
            v-else
            class="text-sm text-n-slate-11"
          >
            {{ t('JRC_GLPI.sentiment.no_findings') }}
          </p>
        </div>
      </div>
      <div
        v-show="section === 'evidence'"
        class="grid gap-2"
      >
        <h4 class="text-sm font-semibold">
          {{ t('JRC_GLPI.sentiment.conversation') }}
        </h4>
        <ol
          v-if="analysis.conversation?.length"
          data-testid="glpi-analysis-conversation"
          class="grid gap-2 text-sm"
        >
          <li
            v-for="record in analysis.conversation"
            :key="record.id"
            class="rounded-xl border border-n-weak p-3"
          >
            <p class="font-semibold">
              {{ record.id }} · {{ time(record.occurred_at) }}
            </p>
            <p class="text-n-slate-11">
              {{ authorLabel(record) }}
              · {{ t(`JRC_GLPI.sentiment.author_roles.${record.role}`) }}
            </p>
            <p class="mt-2 whitespace-pre-wrap break-words">
              {{ record.content }}
            </p>
            <p
              v-if="record.truncated"
              class="text-xs text-n-slate-11"
            >
              {{ t('JRC_GLPI.sentiment.truncated_excerpt') }}
            </p>
          </li>
        </ol>
        <p
          v-else
          class="text-sm text-n-slate-11"
        >
          {{ t('JRC_GLPI.sentiment.transcript_unavailable') }}
        </p>
        <p class="text-sm">
          {{ t('JRC_GLPI.sentiment.evidence_source') }}
        </p>
        <ul
          v-if="report.evidence.length"
          class="grid gap-2 text-sm"
        >
          <li
            v-for="(item, index) in report.evidence"
            :key="index"
            class="grid gap-1 rounded-xl border border-n-weak p-3"
          >
            <span class="break-all font-medium text-n-blue-11">
              {{ item.message_id }}
            </span>
            <p class="whitespace-pre-wrap">{{ item.observation }}</p>
          </li>
        </ul>
        <p
          v-else
          class="text-sm text-n-slate-11"
        >
          {{ t('JRC_GLPI.sentiment.no_evidence') }}
        </p>
        <div
          v-if="analysis.assignment || analysis.author_records?.length"
          class="grid gap-2 border-t border-n-weak pt-3"
        >
          <h4 class="text-sm font-semibold">
            {{ t('JRC_GLPI.sentiment.authorship') }}
          </h4>
          <dl class="grid gap-1 text-sm sm:grid-cols-2">
            <dt>{{ t('JRC_GLPI.sentiment.assigned_technicians') }}</dt>
            <dd>
              {{
                assignmentLabel(
                  analysis.assignment?.technician_ids,
                  analysis.ticket_metadata?.technician,
                  'no_assigned_technicians'
                )
              }}
            </dd>
            <dt>{{ t('JRC_GLPI.sentiment.assigned_groups') }}</dt>
            <dd>
              {{
                assignmentLabel(
                  analysis.assignment?.group_ids,
                  analysis.ticket_metadata?.group,
                  'no_assigned_groups'
                )
              }}
            </dd>
          </dl>
          <ul class="grid gap-2 text-sm">
            <li
              v-for="record in analysis.author_records"
              :key="record.id"
              class="rounded-xl border border-n-weak p-3"
            >
              <p class="font-medium">
                {{ record.id }} · {{ time(record.occurred_at) }}
              </p>
              <p>
                {{ authorLabel(record) }}
                · {{ t(`JRC_GLPI.sentiment.author_roles.${record.role}`) }}
              </p>
              <p v-if="record.courtesy_signal">
                {{ t('JRC_GLPI.sentiment.courtesy_signal') }}
              </p>
              <p v-if="record.writing_review">
                {{ t('JRC_GLPI.sentiment.writing_review') }}
              </p>
            </li>
          </ul>
        </div>
      </div>
    </article>
  </section>
</template>
