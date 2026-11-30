<script setup>
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import {
  analysisReportCells,
  analysisReportColumns,
} from './ticketAnalysisReport';

defineProps({
  rows: { type: Array, required: true },
  selectedId: { type: [String, Number], default: null },
});
const emit = defineEmits(['details', 'open']);
const { t } = useI18n();
</script>

<template>
  <div class="overflow-x-auto rounded-xl border border-n-strong">
    <table class="w-full text-left text-sm">
      <thead class="bg-n-slate-3 text-n-slate-12">
        <tr>
          <th
            v-for="label in analysisReportColumns"
            :key="label"
            scope="col"
            class="p-3"
          >
            {{ label }}
          </th>
          <th
            scope="col"
            class="p-3"
          >
            {{ t('JRC_GLPI.analysis.actions') }}
          </th>
        </tr>
      </thead>
      <tbody>
        <tr
          v-for="row in rows"
          :key="row.ticket_id"
          class="border-t border-n-weak align-top"
          :class="{
            'bg-n-blue-2': String(selectedId) === String(row.ticket_id),
          }"
        >
          <td
            v-for="(cell, index) in analysisReportCells(row)"
            :key="analysisReportColumns[index]"
            class="whitespace-pre-line p-3"
          >
            {{ cell }}
            <span
              v-if="index === 1 && row.status !== 'analyzed'"
              class="mt-1 block text-xs font-semibold"
            >
              {{ t('JRC_GLPI.analysis.batch_state.' + row.status) }}
              <span v-if="row.error">({{ row.error }})</span>
            </span>
          </td>
          <td class="p-3">
            <div class="flex flex-wrap gap-2">
              <Button
                v-if="row.report"
                :label="t('JRC_GLPI.analysis.details')"
                variant="outline"
                @click="emit('details', row)"
              />
              <Button
                :label="t('JRC_GLPI.analysis.open')"
                variant="ghost"
                @click="emit('open', { id: row.ticket_id })"
              />
            </div>
          </td>
        </tr>
      </tbody>
    </table>
  </div>
</template>
