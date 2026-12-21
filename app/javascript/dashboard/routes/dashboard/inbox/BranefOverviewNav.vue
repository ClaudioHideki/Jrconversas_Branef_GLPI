<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';

const props = defineProps({
  current: { type: String, required: true },
  tools: { type: Array, required: true },
  otherTools: { type: Array, required: true },
  ready: { type: Boolean, required: true },
});
const emit = defineEmits(['select', 'customer']);
const { t } = useI18n();
const expanded = ref(false);
const moreButton = ref(null);
const activeExtra = computed(() =>
  props.otherTools.find(item => item.key === props.current)
);
const buttonClass = selected =>
  selected
    ? 'border-n-brand bg-n-brand text-white'
    : 'border-n-weak bg-n-solid-1 text-n-blue-11 hover:bg-n-blue-2';

function closeExtras() {
  if (!expanded.value) return;
  expanded.value = false;
  moreButton.value?.focus();
}
function openCustomer() {
  expanded.value = false;
  emit('customer');
}
function select(key) {
  expanded.value = false;
  emit('select', key);
}
function selectExtra(key) {
  closeExtras();
  emit('select', key);
}
watch(
  () => props.current,
  () => {
    expanded.value = false;
  }
);
</script>

<template>
  <nav
    data-testid="branef-overview-nav"
    :aria-label="t('JRC_CONTACT_CENTER.INBOX_360.OVERVIEW')"
    class="shrink-0 border-b border-n-weak bg-n-slate-2 px-3 py-2 text-sm"
    @keydown.esc="closeExtras"
  >
    <div class="flex flex-wrap items-center gap-1.5">
      <button
        v-for="item in tools"
        :key="item.key"
        type="button"
        :data-conversation-tool="item.key"
        :title="item.label(t)"
        :disabled="!ready"
        :aria-pressed="current === item.key"
        class="inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 font-semibold focus-visible:ring-2 focus-visible:ring-n-brand disabled:opacity-50"
        :class="buttonClass(current === item.key)"
        @click="select(item.key)"
      >
        <span :class="item.icon" class="size-4" aria-hidden="true" />
        {{ item.short(t) }}
      </button>
      <button
        type="button"
        aria-haspopup="dialog"
        class="inline-flex items-center gap-1.5 rounded-lg border border-n-weak bg-n-solid-1 px-3 py-1.5 font-semibold text-n-blue-11 hover:bg-n-blue-2 focus-visible:ring-2 focus-visible:ring-n-brand"
        @click="openCustomer"
      >
        <span class="i-lucide-contact-round size-4" aria-hidden="true" />
        {{ t('JRC_CONTACT_CENTER.INBOX_360.CUSTOMER') }}
      </button>
      <button
        type="button"
        data-overview-protocols
        :aria-pressed="current === 'OVERVIEW'"
        class="inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 font-semibold focus-visible:ring-2 focus-visible:ring-n-brand"
        :class="buttonClass(current === 'OVERVIEW')"
        @click="select('OVERVIEW')"
      >
        <span class="i-lucide-tickets size-4" aria-hidden="true" />
        {{ t('JRC_CONTACT_CENTER.INBOX.PROTOCOLS_TAB') }}
      </button>
      <button
        v-if="otherTools.length"
        ref="moreButton"
        type="button"
        :aria-expanded="expanded"
        :title="t('JRC_CONTACT_CENTER.INBOX.OTHER_TOOLS')"
        class="inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 font-semibold focus-visible:ring-2 focus-visible:ring-n-brand sm:ms-auto"
        :class="buttonClass(!!activeExtra || expanded)"
        @click="expanded = !expanded"
      >
        {{ activeExtra?.label || t('JRC_CONTACT_CENTER.INBOX.OTHER_TOOLS') }}
        <span
          class="i-lucide-chevron-down size-4"
          :class="{ 'rotate-180': expanded }"
          aria-hidden="true"
        />
      </button>
    </div>
    <div
      v-if="expanded"
      class="mt-2 flex max-h-32 flex-wrap gap-1.5 overflow-y-auto border-t border-n-weak pt-2"
    >
      <button
        v-for="item in otherTools"
        :key="item.key"
        type="button"
        :disabled="item.disabled"
        :aria-pressed="current === item.key"
        class="rounded-lg border px-3 py-1.5 text-xs font-semibold focus-visible:ring-2 focus-visible:ring-n-brand disabled:opacity-50"
        :class="buttonClass(current === item.key)"
        @click="selectExtra(item.key)"
      >
        {{ item.label }}
      </button>
    </div>
  </nav>
</template>
