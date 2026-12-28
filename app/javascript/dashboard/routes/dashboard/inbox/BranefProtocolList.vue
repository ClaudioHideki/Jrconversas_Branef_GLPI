<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import ConversationApi from 'dashboard/api/inbox/conversation';
import { serviceDeskRouteName } from '../serviceDesk/routeDefinitions';

const props = defineProps({
  accountId: { type: Number, required: true },
  conversationId: { type: Number, required: true },
  entries: { type: Array, required: true },
  cursor: { type: String, default: null },
});
const { t } = useI18n();
const label = key => t(`JRC_CONTACT_CENTER.INBOX.PROTOCOL_VIEW.${key}`);
const search = ref('');
const links = ref({});
const linkError = ref(false);
const checking = ref(false);
const refresh = ref(0);
const selected = ref(null);
const detail = ref(null);
const busy = ref(false);
const failed = ref(false);
const ticket = entry => entry.ticket || links.value[entry.protocol];
const matches = computed(() => {
  const term = search.value.trim().toLowerCase();
  return props.entries.filter(entry =>
    [entry.protocol, ticket(entry) ? `GLPI #${ticket(entry)}` : ''].some(
      value => value.toLowerCase().includes(term)
    )
  );
});
const format = value =>
  new Date(value).toLocaleString('pt-BR', {
    dateStyle: 'short',
    timeStyle: 'short',
  });

watch(
  [() => props.entries, () => props.cursor, refresh],
  async (_, previous, onCleanup) => {
    let current = true;
    onCleanup(() => {
      current = false;
    });
    selected.value = null;
    links.value = {};
    linkError.value = false;
    checking.value = !!props.cursor;
    async function readPage(cursor) {
      if (!cursor) return;
      const { data } = await ConversationApi.branefProtocolLinks(
        props.conversationId,
        cursor
      );
      if (!current) return;
      Object.assign(links.value, data.tickets);
      if (data.incomplete) linkError.value = true;
      if (
        data.next_link_id &&
        String(data.next_link_id).localeCompare(cursor, 'en', {
          numeric: true,
        }) <= 0
      ) {
        linkError.value = true;
        return;
      }
      await readPage(data.next_link_id);
    }
    try {
      await readPage(props.cursor);
    } catch {
      if (current) linkError.value = true;
    } finally {
      if (current) checking.value = false;
    }
  },
  { immediate: true }
);

let generation = 0;
async function loadMessages() {
  if (!selected.value || busy.value) return;
  generation += 1;
  const version = generation;
  const protocol = selected.value;
  failed.value = false;
  busy.value = true;
  try {
    const { data } = await ConversationApi.branefProtocol(
      props.conversationId,
      protocol,
      detail.value?.next_after || null
    );
    if (version !== generation) return;
    if (data.protocol !== protocol) {
      failed.value = true;
      return;
    }
    detail.value = {
      ...data,
      messages: [...(detail.value?.messages || []), ...data.messages],
    };
  } catch {
    if (version === generation) failed.value = true;
  } finally {
    if (version === generation) busy.value = false;
  }
}
watch(
  selected,
  value => {
    generation += 1;
    detail.value = null;
    busy.value = false;
    failed.value = false;
    if (value) loadMessages();
  },
  { flush: 'sync' }
);
</script>

<template>
  <div class="mb-3 flex flex-wrap items-center gap-2">
    <input
      v-model="search"
      type="search"
      class="m-0 max-w-md rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm"
      :aria-label="label('SEARCH')"
      :placeholder="label('SEARCH')"
    />
    <span v-if="checking" role="status">{{ label('CHECKING') }}</span>
    <button
      v-else-if="linkError"
      type="button"
      class="text-n-blue-11 underline"
      @click="refresh++"
    >
      {{ label('RETRY_LINKS') }}
    </button>
  </div>
  <p v-if="!matches.length && !checking" role="status">
    {{ label('NO_RESULTS') }}
  </p>
  <article
    v-for="entry in matches"
    :key="entry.protocol"
    class="mb-1 overflow-hidden rounded-lg border"
    :class="
      entry.closed
        ? 'border-n-weak bg-n-solid-1'
        : 'border-n-teal-6 bg-n-teal-2'
    "
  >
    <div class="flex flex-wrap items-center gap-x-3 px-3 py-1">
      <button
        type="button"
        :data-protocol="entry.protocol"
        :aria-expanded="selected === entry.protocol"
        class="flex items-center gap-2 rounded py-2 font-semibold text-n-blue-11 hover:underline focus-visible:ring-2 focus-visible:ring-n-brand"
        @click="selected = selected === entry.protocol ? null : entry.protocol"
      >
        <span
          aria-hidden="true"
          class="i-lucide-chevron-right size-4"
          :class="{ 'rotate-90': selected === entry.protocol }"
        />
        {{ entry.protocol }}
      </button>
      <router-link
        v-if="ticket(entry)"
        :to="{
          name: serviceDeskRouteName('detail'),
          params: { accountId, ticketId: ticket(entry) },
        }"
        target="_blank"
        rel="noopener noreferrer"
        :title="label('OPEN_TICKET')"
        class="inline-flex items-center gap-1 rounded bg-n-blue-2 px-2 py-1 font-medium text-n-blue-11 hover:underline"
      >
        {{ `GLPI #${ticket(entry)}` }}
        <span aria-hidden="true" class="i-lucide-external-link size-3" />
      </router-link>
      <span
        v-else-if="entry.link_state || !checking"
        class="text-xs text-n-slate-11"
      >
        {{ label(entry.link_state || 'UNAVAILABLE') }}
      </span>
      <span class="ml-auto text-xs font-medium text-n-slate-11">{{
        entry.closed
          ? t('JRC_CONTACT_CENTER.INBOX.CYCLE_CLOSED')
          : t('JRC_CONTACT_CENTER.INBOX.CYCLE_ACTIVE')
      }}</span>
    </div>
    <div
      v-if="selected === entry.protocol"
      class="border-t border-n-weak bg-n-slate-2 p-3"
    >
      <template v-if="detail">
        <div
          class="mb-3 flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-n-slate-11"
        >
          <strong class="text-n-slate-12">{{ label(detail.outcome) }}</strong>
          <span v-if="detail.started_at">{{
            `${label('FROM')} · ${format(detail.started_at)}`
          }}</span>
          <span v-if="detail.closed_at">{{
            `${label('UNTIL')} · ${format(detail.closed_at)}`
          }}</span>
          <span v-if="detail.returned_at">{{
            `${label('RETURN')} · ${format(detail.returned_at)}`
          }}</span>
        </div>
        <ol class="m-0 max-h-80 list-none space-y-2 overflow-y-auto">
          <li
            v-for="message in detail.messages"
            :key="message.id"
            class="rounded-lg bg-n-solid-1 px-3 py-2"
          >
            <div class="flex items-center gap-2 text-xs text-n-slate-11">
              <strong>{{ message.author || label(message.role) }}</strong>
              <time v-if="message.at">{{ format(message.at) }}</time>
            </div>
            <p class="m-0 whitespace-pre-wrap break-words">
              {{ message.text || label('MEDIA') }}
            </p>
          </li>
        </ol>
        <p v-if="!detail.messages.length">{{ label('EMPTY') }}</p>
      </template>
      <p v-if="busy" role="status">{{ label('LOADING') }}</p>
      <button
        v-else-if="failed || detail?.next_after"
        type="button"
        class="mt-2 text-n-blue-11 underline"
        @click="loadMessages"
      >
        {{ failed ? label('RETRY') : label('MORE') }}
      </button>
    </div>
  </article>
</template>
