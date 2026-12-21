<script setup>
import { computed } from 'vue';
import { useRoute } from 'vue-router';
import { reportViews, useBranefReports } from '../useBranefReports';

const route = useRoute();
const { isBranefAdmin, view } = useBranefReports();
const backLabel = 'Voltar';
const navLabel = 'Relatórios da BRANEF';

const showBackButton = computed(
  () => route.name && route.name !== 'account_overview_reports'
);
</script>

<template>
  <div class="w-full overflow-auto bg-n-background px-4 sm:px-6">
    <div
      class="mx-auto pb-12"
      :class="route.name === 'telephony_reports' ? 'w-full' : 'max-w-7xl'"
    >
      <nav
        v-if="isBranefAdmin"
        :aria-label="navLabel"
        class="flex flex-wrap gap-2 border-b border-n-weak pb-3 pt-5"
      >
        <RouterLink
          v-for="item in reportViews"
          :key="item.key"
          :to="{ name: 'account_overview_reports', query: { view: item.key } }"
          :aria-current="
            view === item.key && !showBackButton ? 'page' : undefined
          "
          class="inline-flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium"
          :class="
            view === item.key
              ? 'bg-n-blue-3 text-n-blue-11'
              : 'text-n-slate-11 hover:bg-n-alpha-2'
          "
        >
          <span :class="item.icon" class="size-4" />
          {{ item.label }}
        </RouterLink>
      </nav>
      <div v-else-if="showBackButton" class="pt-4">
        <RouterLink
          :to="{ name: 'account_overview_reports' }"
          class="inline-flex h-9 items-center gap-2 rounded-xl border border-n-weak bg-n-solid-1 px-3 text-sm font-semibold text-n-brand hover:border-n-blue-6"
        >
          <span class="i-lucide-arrow-left size-4" />
          {{ backLabel }}
        </RouterLink>
      </div>

      <router-view />
    </div>
  </div>
</template>
