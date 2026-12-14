<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { branefHandling } from './branefHandling';

const props = defineProps({ chat: { type: Object, required: true } });
const { t } = useI18n();
const phase = computed(() => branefHandling(props.chat));
const icons = {
  bot: 'i-lucide-bot',
  human: 'i-lucide-user-round',
  waiting: 'i-lucide-users-round',
};
const colors = {
  bot: 'border-n-violet-6 bg-n-violet-3 text-n-violet-12',
  human: 'border-n-teal-6 bg-n-teal-3 text-n-teal-12',
  waiting: 'border-n-amber-6 bg-n-amber-3 text-n-amber-12',
};
</script>

<template>
  <span
    v-if="phase"
    :data-branef-handling="phase"
    role="status"
    class="inline-flex max-w-full shrink-0 items-center gap-1 rounded-full border px-2 py-1 text-[11px] font-semibold"
    :class="colors[phase]"
  >
    <span class="size-3.5 shrink-0" :class="icons[phase]" aria-hidden="true" />
    {{ t(`JRC_CONTACT_CENTER.INBOX_360.HANDLING.${phase.toUpperCase()}`) }}
  </span>
</template>
