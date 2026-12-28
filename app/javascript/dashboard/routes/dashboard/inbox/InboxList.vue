<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRoute, useRouter } from 'vue-router';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import wootConstants from 'dashboard/constants/globals';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import { hasPermissions } from 'dashboard/helper/permissionsHelper';
import {
  CHANNEL_TYPES,
  getInboxChannelKey,
  INBOX_CHANNEL_PRESENTATION,
} from 'dashboard/helper/inbox';
import JrcContactCenterAPI from 'dashboard/api/jrcContactCenter';
import ConversationAPI from 'dashboard/api/conversations';

import HoyaInboxWorkspace from './HoyaInboxWorkspace.vue';
import { matchesBranefQueue } from './branefHandling';
import {
  ASSIGNEE_FILTERS,
  matchesAssigneeFilter,
  canManageAssigneeFilters,
  assigneeFilterOptions as buildAssigneeFilterOptions,
  resolveAssigneeFilter as resolveAssigneeFilterValue,
} from './omnichannelFilters';

const route = useRoute();
const router = useRouter();
const store = useStore();
const { t } = useI18n();

const page = ref(1);
const branefWorkspace = ref(false);
const workspacePage = ref(null);
const canFilterHandling = ref(false);
const handlingFilter = computed(() =>
  canFilterHandling.value &&
  ['bot', 'human', 'waiting', 'active', 'needs_reply', 'in_service'].includes(
    route.query.handling
  )
    ? route.query.handling
    : 'all'
);
const defaultStatus = () =>
  branefWorkspace.value && canFilterHandling.value
    ? 'all'
    : wootConstants.STATUS_TYPE.OPEN;
const resolveStatus = value =>
  ['open', 'pending', 'all'].includes(value) ? value : defaultStatus();
const statusFilter = ref(resolveStatus(route.query.status));
const channelFilter = ref(route.query.channel || 'all');
const assigneeFilter = ref(ASSIGNEE_FILTERS.ME);
const sharedScope = ref({ enabled: false, inbox_ids: [] });
const supervisedInboxIds = ref([]);
const voiceCalls = ref([]);
const voiceLoading = ref(false);
const contactCenterContext = ref(null);
const voiceError = ref(false);
const isInitializing = ref(true);
const restoringWindow = ref(false);
let accountGeneration = 0;
let voiceGeneration = 0;
let sharingGeneration = 0;
let listGeneration = 0;
let listRequests = 0;
let sharingRequest = false;
let sharingDirty = false;
let sharingTimer;
let lastSelection;
let loadedWindow;
const windowKey = () =>
  JSON.stringify([
    accountId.value,
    currentUser.value?.id,
    route.query.channel,
    route.query.status,
    route.query.assignee,
    route.query.handling,
  ]);

const accountId = computed(() => Number(route.params.accountId));
const currentUser = useMapGetter('getCurrentUser');
const conversationListAccessVersion = useMapGetter(
  'getConversationListAccessVersion'
);
const inboxes = useMapGetter('inboxes/getAllInboxes');
const inboxById = useMapGetter('inboxes/getInboxById');
const allStatusConversations = useMapGetter('getAllStatusChats');
const isLoading = useMapGetter('getChatListLoadingStatus');
const conversationError = useMapGetter('getChatListErrorStatus');
const hasEndReached = useMapGetter('conversationPage/getHasEndReached');
const isFeatureEnabledOnAccount = useMapGetter(
  'accounts/isFeatureEnabledonAccount'
);

const currentAccount = computed(() =>
  currentUser.value?.accounts?.find(
    account => Number(account.id) === accountId.value
  )
);

const accountPermissions = computed(
  () => currentAccount.value?.permissions || []
);
// SIP already has its own authorized route and credential checks. Its central
// presentation must not depend on enabling the external Contact Center API.
const hasSoftphoneAccess = computed(
  () =>
    Boolean(currentAccount.value) &&
    hasPermissions(
      router.resolve({
        name: 'ramal_index',
        params: { accountId: accountId.value },
      }).meta.permissions,
      accountPermissions.value
    )
);

const canManageAssignments = computed(
  () =>
    supervisedInboxIds.value.length > 0 ||
    canManageAssigneeFilters({
      role: store.getters.getCurrentRole,
      customRoleId: store.getters.getCurrentCustomRoleId,
      permissions: accountPermissions.value,
    })
);

const hasContactCenter = computed(
  () =>
    isFeatureEnabledOnAccount.value(
      accountId.value,
      FEATURE_FLAGS.JRC_CONTACT_CENTER
    ) === true &&
    accountPermissions.value.some(permission =>
      ['administrator', 'agent', 'jrc_contact_center_view'].includes(permission)
    )
);

const assigneeFilterOptions = computed(() =>
  buildAssigneeFilterOptions(
    canManageAssignments.value,
    sharedScope.value.enabled
  ).map(option => ({
    ...option,
    label: {
      me: t('JRC_CONTACT_CENTER.INBOX.ASSIGNEE.ME'),
      mine_or_shared: t('JRC_CONTACT_CENTER.INBOX.ASSIGNEE.MINE_OR_SHARED'),
      unassigned: t('JRC_CONTACT_CENTER.INBOX.ASSIGNEE.UNASSIGNED'),
      all: t('JRC_CONTACT_CENTER.INBOX.ASSIGNEE.ALL'),
    }[option.key],
  }))
);

const resolveAssigneeFilter = value =>
  resolveAssigneeFilterValue(
    value ||
      (branefWorkspace.value &&
      canFilterHandling.value &&
      canManageAssignments.value
        ? 'all'
        : undefined),
    canManageAssignments.value,
    sharedScope.value.enabled
  );

const statusFilterOptions = computed(() => [
  { key: 'open', label: t('JRC_CONTACT_CENTER.INBOX.STATUSES.OPEN') },
  { key: 'pending', label: t('JRC_CONTACT_CENTER.INBOX.STATUSES.PENDING') },
  { key: 'all', label: t('JRC_CONTACT_CENTER.INBOX.STATUSES.ALL') },
]);

const socialChannelKeys = [
  CHANNEL_TYPES.FACEBOOK,
  CHANNEL_TYPES.INSTAGRAM,
  CHANNEL_TYPES.TIKTOK,
];

const configuredChannelKeys = computed(() => [
  ...new Set((inboxes.value || []).map(getInboxChannelKey)),
]);

const hasSocialChannels = computed(() =>
  configuredChannelKeys.value.some(key => socialChannelKeys.includes(key))
);

const individualChannelKeys = computed(() =>
  configuredChannelKeys.value.filter(key => !socialChannelKeys.includes(key))
);

const channelFilterOptions = computed(() => [
  {
    key: 'all',
    label: t('JRC_CONTACT_CENTER.INBOX.CHANNELS.ALL'),
    icon: 'i-lucide-inbox',
    iconClass: 'text-n-blue-10',
  },
  ...(hasContactCenter.value || hasSoftphoneAccess.value
    ? [
        {
          key: 'voice',
          label: t('JRC_CONTACT_CENTER.INBOX.CHANNELS.VOICE'),
          icon: 'i-lucide-phone-call',
          iconClass: 'text-n-teal-10',
        },
      ]
    : []),
  ...(hasSocialChannels.value
    ? [
        {
          key: 'social',
          label: t('JRC_CONTACT_CENTER.INBOX.CHANNELS.SOCIAL'),
          icon: 'i-lucide-share-2',
          iconClass: 'text-n-ruby-10',
        },
      ]
    : []),
  ...individualChannelKeys.value.map(key => ({
    key,
    ...(INBOX_CHANNEL_PRESENTATION[key] || INBOX_CHANNEL_PRESENTATION.api),
  })),
]);

const matchesChannel = inbox => {
  const channelKey = getInboxChannelKey(inbox);
  return channelFilter.value === 'social'
    ? socialChannelKeys.includes(channelKey)
    : channelKey === channelFilter.value;
};

const workspaceInboxIds = computed(() =>
  ['all', 'voice'].includes(channelFilter.value)
    ? undefined
    : inboxes.value.filter(matchesChannel).map(inbox => inbox.id)
);

const conversationFilters = computed(() => ({
  assigneeType: assigneeFilter.value,
  includeParticipating:
    !branefWorkspace.value || assigneeFilter.value !== ASSIGNEE_FILTERS.ME,
  status: statusFilter.value,
  sortBy: wootConstants.SORT_BY_TYPE.LAST_ACTIVITY_AT_DESC,
  page: page.value,
  ...(branefWorkspace.value && {
    branefWorkspace: true,
    workspaceInboxIds: workspaceInboxIds.value,
  }),
  // Vuex merges updates. Clear the previous type when returning to all.
  handling: handlingFilter.value === 'all' ? undefined : handlingFilter.value,
}));

const acceptSharedScope = scope => {
  supervisedInboxIds.value = Array.isArray(scope?.supervised_inbox_ids)
    ? scope.supervised_inbox_ids.filter(
        id => Number.isSafeInteger(id) && id > 0
      )
    : [];
  const valid =
    scope?.enabled === true &&
    Array.isArray(scope.inbox_ids) &&
    scope.inbox_ids.every(id => Number.isInteger(id) && id > 0);
  sharedScope.value = valid ? scope : { enabled: false, inbox_ids: [] };
  if (!valid && assigneeFilter.value === ASSIGNEE_FILTERS.MINE_OR_SHARED) {
    assigneeFilter.value = ASSIGNEE_FILTERS.ME;
    store.dispatch('updateChatListFilters', conversationFilters.value);
  }
};

const conversations = computed(() => {
  const items = allStatusConversations
    .value({
      assigneeType: assigneeFilter.value,
      status: statusFilter.value,
    })
    .filter(
      conversation =>
        (branefWorkspace.value &&
          canFilterHandling.value &&
          store.getters.getCurrentRole === 'administrator' &&
          store.getters.getCurrentCustomRoleId === null) ||
        inboxes.value.some(
          inbox => Number(inbox.id) === Number(conversation.inbox_id)
        )
    )
    .filter(conversation => {
      if (
        branefWorkspace.value &&
        assigneeFilter.value === ASSIGNEE_FILTERS.ME
      ) {
        return (
          conversation.meta?.assignee_type !== 'AgentBot' &&
          Boolean(currentUser.value?.id) &&
          Number(conversation.meta?.assignee?.id) ===
            Number(currentUser.value.id)
        );
      }
      return matchesAssigneeFilter(
        conversation,
        assigneeFilter.value,
        currentUser.value?.id,
        sharedScope.value.inbox_ids,
        sharedScope.value.bot_inbox_ids
      );
    });

  if (channelFilter.value === 'all') return items;
  if (channelFilter.value === 'voice') return [];

  return items.filter(conversation =>
    matchesChannel(inboxById.value(conversation.inbox_id))
  );
});

const currentConversationId = computed(() =>
  route.params.type === 'conversation' ? Number(route.params.id) : null
);
const currentCallId = computed(() =>
  route.params.type === 'call' ? Number(route.params.id) : null
);
const isCurrentListLoading = computed(() =>
  channelFilter.value === 'voice'
    ? voiceLoading.value
    : isLoading.value || (channelFilter.value === 'all' && voiceLoading.value)
);

// A page response knows how many rows are still outside the loaded window.
// Live status/assignment changes affect only the rows visible in that window.
const workspaceVisibleCount = computed(() => {
  if (channelFilter.value === 'voice' || handlingFilter.value === 'all') {
    return conversations.value.length;
  }
  return conversations.value.filter(conversation =>
    matchesBranefQueue(conversation, handlingFilter.value)
  ).length;
});
const workspaceTotal = computed(() => {
  if (!Number.isInteger(workspacePage.value?.workspace_total)) return undefined;
  return workspaceVisibleCount.value + workspacePage.value.remaining;
});
const workspaceHasGap = computed(
  () =>
    workspacePage.value?.workspace_has_more === false &&
    workspacePage.value.remaining > 0
);

const canLoadMore = computed(
  () =>
    channelFilter.value !== 'voice' &&
    !isLoading.value &&
    !conversationError.value &&
    (branefWorkspace.value
      ? workspacePage.value?.workspace_has_more === true ||
        workspaceHasGap.value
      : !hasEndReached.value(assigneeFilter.value))
);

// Drop absence proof before re-reading. Coalesce event bursts behind one batch request.
const refreshSharedScope = async () => {
  if (
    isInitializing.value ||
    assigneeFilter.value !== ASSIGNEE_FILTERS.MINE_OR_SHARED
  )
    return;
  sharingGeneration += 1;
  const request = sharingGeneration;
  const generation = accountGeneration;
  // Keep only explicitly configured support inboxes while refreshing. Dynamic
  // absence-based sharing must still wait for fresh proof before rendering.
  const configured = branefWorkspace.value
    ? sharedScope.value.inbox_ids.filter(id =>
        sharedScope.value.bot_inbox_ids?.includes(id)
      )
    : [];
  sharedScope.value = { ...sharedScope.value, inbox_ids: configured };
  if (document.visibilityState === 'hidden') return;
  if (sharingRequest || listRequests) {
    sharingDirty = true;
    return;
  }
  sharingRequest = true;
  sharingDirty = false;
  try {
    const response = await ConversationAPI.sharedContext(accountId.value);
    if (request === sharingGeneration && generation === accountGeneration)
      acceptSharedScope(response.data?.meta?.shared_scope);
  } catch {
    if (request === sharingGeneration && generation === accountGeneration)
      acceptSharedScope(null);
  } finally {
    sharingRequest = false;
    if (sharingDirty) refreshSharedScope();
  }
};

const fetchConversations = async ({ reset = false } = {}) => {
  listGeneration += 1;
  const request = listGeneration;
  sharingGeneration += 1;
  if (reset) {
    page.value = 1;
    workspacePage.value = null;
    store.dispatch('conversationPage/reset');
    store.dispatch('emptyAllConversations');
  }
  store.dispatch('updateChatListFilters', conversationFilters.value);
  const generation = accountGeneration;
  listRequests += 1;
  try {
    const data = await store.dispatch('fetchAllConversations');
    if (generation === accountGeneration && request === listGeneration) {
      if (
        data?.meta?.shared_scope ||
        assigneeFilter.value === ASSIGNEE_FILTERS.MINE_OR_SHARED
      )
        acceptSharedScope(data?.meta?.shared_scope);
      if (branefWorkspace.value) {
        const total = data?.meta?.workspace_total;
        workspacePage.value = data?.meta
          ? {
              ...data.meta,
              remaining: Number.isInteger(total)
                ? Math.max(0, total - workspaceVisibleCount.value)
                : 0,
            }
          : null;
        if (data?.meta) {
          loadedWindow = { key: windowKey(), pages: page.value };
          restoreSelection();
        }
      }
      return true;
    }
    return false;
  } finally {
    listRequests -= 1;
    if (!listRequests && sharingDirty) refreshSharedScope();
  }
};

const fetchVoiceCalls = async () => {
  voiceGeneration += 1;
  const version = voiceGeneration;
  voiceError.value = false;
  if (!hasContactCenter.value) {
    voiceCalls.value = [];
    contactCenterContext.value = null;
    voiceLoading.value = false;
    return;
  }

  voiceLoading.value = true;
  try {
    const [callsResponse, contextResponse] = await Promise.all([
      JrcContactCenterAPI.calls(accountId.value, {
        limit: 50,
        assignee_type:
          assigneeFilter.value === ASSIGNEE_FILTERS.MINE_OR_SHARED
            ? ASSIGNEE_FILTERS.ME
            : assigneeFilter.value,
      }),
      JrcContactCenterAPI.context(accountId.value),
    ]);
    if (version !== voiceGeneration) return;
    voiceCalls.value = callsResponse.data.items || [];
    contactCenterContext.value = contextResponse.data;
  } catch {
    if (version === voiceGeneration) {
      voiceCalls.value = [];
      contactCenterContext.value = null;
      voiceError.value = true;
    }
  } finally {
    if (version === voiceGeneration) voiceLoading.value = false;
  }
};

// Only remember an ID. A newly authorized response must contain it before
// restoring the detail. Never retain conversation data across a scope change.
const restoreSelection = () => {
  if (!lastSelection || route.params.id || channelFilter.value === 'voice')
    return;
  const { id, account, user } = lastSelection;
  if (account !== accountId.value || user !== currentUser.value?.id) return;
  const visible = conversations.value.some(
    row => row.id === id && matchesBranefQueue(row, handlingFilter.value)
  );
  if (!visible) return;
  lastSelection = null;
  router.replace({
    name: 'inbox_view_conversation',
    params: { accountId: route.params.accountId, type: 'conversation', id },
    query: route.query,
  });
};

const replaceInboxRoute = query => {
  if (branefWorkspace.value && currentConversationId.value) {
    lastSelection = {
      id: currentConversationId.value,
      user: currentUser.value?.id,
      account: accountId.value,
    };
  }
  return router.replace({
    name: 'inbox_view',
    params: { accountId: route.params.accountId },
    query,
  });
};

const setChannelFilter = async key => {
  channelFilter.value = key;
  await replaceInboxRoute({
    ...route.query,
    channel: key === 'all' ? undefined : key,
    assignee: assigneeFilter.value,
  });
};

const sharedOpenKey = computed(() => {
  if (!branefWorkspace.value) return '';
  if (canManageAssignments.value) return ASSIGNEE_FILTERS.ALL;
  return sharedScope.value.enabled ? ASSIGNEE_FILTERS.MINE_OR_SHARED : '';
});

const openScope = async mine => {
  if (!sharedOpenKey.value) return;
  await replaceInboxRoute({
    ...route.query,
    assignee: mine ? ASSIGNEE_FILTERS.ME : sharedOpenKey.value,
    status: 'open',
    handling: undefined,
  });
};

const openQueue = key => {
  if (!branefWorkspace.value || !canFilterHandling.value) return;
  return replaceInboxRoute({
    ...route.query,
    channel: undefined,
    assignee: sharedOpenKey.value || assigneeFilter.value,
    status: 'all',
    handling: key === 'all' ? undefined : key,
  });
};

const setAssigneeFilter = async key => {
  const resolved = resolveAssigneeFilter(key);
  if (resolved === assigneeFilter.value) return;

  assigneeFilter.value = resolved;
  await replaceInboxRoute({
    ...route.query,
    assignee: resolved,
    channel: channelFilter.value === 'all' ? undefined : channelFilter.value,
  });
};

const setHandlingFilter = async key => {
  if (!canFilterHandling.value || key === handlingFilter.value) return;

  await replaceInboxRoute({
    ...route.query,
    handling: key === 'all' ? undefined : key,
  });
};

const setStatusFilter = async key => {
  const resolved = resolveStatus(key);
  if (resolved === statusFilter.value) return;
  statusFilter.value = resolved;
  await replaceInboxRoute({
    ...route.query,
    status: resolved === defaultStatus() ? undefined : resolved,
  });
};

const openConversation = conversation => {
  lastSelection = null;
  if (currentConversationId.value === conversation.id) return;
  router.push({
    name: 'inbox_view_conversation',
    params: {
      accountId: route.params.accountId,
      type: 'conversation',
      id: conversation.id,
    },
    query: route.query,
  });
};

const openVoiceCall = call => {
  lastSelection = null;
  if (currentCallId.value === call.id) return;
  router.push({
    name: 'inbox_view_conversation',
    params: {
      accountId: route.params.accountId,
      type: 'call',
      id: call.id,
    },
    query: route.query,
  });
};

const loadMore = async () => {
  if (!canLoadMore.value) return;
  const lastRequestedPage = workspaceHasGap.value ? page.value : page.value + 1;
  if (!workspaceHasGap.value) {
    page.value = lastRequestedPage;
    if (!(await fetchConversations()) || !workspaceHasGap.value) return;
  }

  // Activity can move a row across the page boundary between requests.
  // Restart this filter once and keep the retry available if it moves again.
  if (!(await fetchConversations({ reset: true }))) return;
  while (
    page.value < lastRequestedPage &&
    workspacePage.value?.workspace_has_more
  ) {
    page.value += 1;
    // Each page depends on the preceding response and its cursor.
    // eslint-disable-next-line no-await-in-loop
    if (!(await fetchConversations())) return;
  }
};

const inboxFor = conversation => inboxById.value(conversation.inbox_id) || {};

const restoreWindow = async pages => {
  if (!(await fetchConversations({ reset: true }))) return;
  while (
    branefWorkspace.value &&
    page.value < pages &&
    workspacePage.value?.workspace_has_more
  ) {
    page.value += 1;
    // Rebuild only from newly authorized pages, in server order.
    // eslint-disable-next-line no-await-in-loop
    if (!(await fetchConversations())) break;
  }
};

watch(
  () => route.query.channel,
  key => {
    const available = channelFilterOptions.value.some(
      option => option.key === key
    );
    channelFilter.value = available ? key : 'all';
    if (branefWorkspace.value && !isInitializing.value)
      fetchConversations({ reset: true });
  }
);

watch(
  [
    () => JSON.stringify(inboxes.value),
    () =>
      allStatusConversations
        .value({ status: statusFilter.value })
        .map(conversation =>
          [
            conversation.id,
            conversation.inbox_id,
            conversation.updated_at,
            conversation.status,
            conversation.meta?.assignee?.id,
            conversation.meta?.assignee_type,
            conversation.meta?.team?.id,
          ].join(':')
        )
        .join('|'),
  ],
  refreshSharedScope
);

onMounted(() => {
  // Broker automation changes need not emit a local inbox event. Bound freshness while visible.
  sharingTimer = setInterval(refreshSharedScope, 15000);
  document.addEventListener('visibilitychange', refreshSharedScope);
});

watch(
  [
    accountId,
    conversationListAccessVersion,
    () => route.query.assignee,
    () => route.query.status,
    () => route.query.handling,
    canManageAssignments,
    () => store.getters.getCurrentCustomRoleId,
    () => accountPermissions.value.join(','),
    hasContactCenter,
  ],
  async () => {
    restoringWindow.value = loadedWindow?.key === windowKey();
    const pages = restoringWindow.value ? loadedWindow.pages : 1;
    accountGeneration += 1;
    sharingGeneration += 1;
    sharingDirty = false;
    const version = accountGeneration;
    isInitializing.value = true;
    voiceGeneration += 1;
    page.value = 1;
    statusFilter.value = resolveStatus(route.query.status);
    // Invalidate the previous request key and end marker before awaiting routing metadata.
    store.dispatch('updateChatListFilters', conversationFilters.value);
    store.dispatch('conversationPage/reset');
    voiceCalls.value = [];
    contactCenterContext.value = null;
    voiceError.value = false;
    canFilterHandling.value = false;
    branefWorkspace.value = false;
    workspacePage.value = null;
    sharedScope.value = { enabled: false, inbox_ids: [] };
    store.dispatch('clearSelectedState');
    store.dispatch('emptyAllConversations');

    if (!inboxes.value?.length) await store.dispatch('inboxes/get');
    if (version !== accountGeneration) return;

    try {
      const response = await ConversationAPI.sharedContext(accountId.value);
      if (version !== accountGeneration) return;
      canFilterHandling.value =
        response.data?.meta?.branef_handling_filter === true;
      branefWorkspace.value = response.data?.meta?.branef_workspace === true;
      acceptSharedScope(response.data?.meta?.shared_scope);
    } catch {
      // Keep the individual scope when a fresh routing snapshot is unavailable.
    }
    if (version !== accountGeneration) return;

    assigneeFilter.value = resolveAssigneeFilter(route.query.assignee);
    statusFilter.value = resolveStatus(route.query.status);
    channelFilter.value = channelFilterOptions.value.some(
      option => option.key === route.query.channel
    )
      ? route.query.channel
      : 'all';

    await Promise.all([
      restoreWindow(pages).finally(() => {
        if (version === accountGeneration) isInitializing.value = false;
      }),
      fetchVoiceCalls(),
    ]);
  },
  { immediate: true }
);

onBeforeUnmount(() => {
  accountGeneration += 1;
  voiceGeneration += 1;
  sharingGeneration += 1;
  listGeneration += 1;
  sharingDirty = false;
  clearInterval(sharingTimer);
  document.removeEventListener('visibilitychange', refreshSharedScope);
});
</script>

<template>
  <HoyaInboxWorkspace
    :key="accountId"
    :account-id="accountId"
    :calls="voiceCalls"
    :conversations="conversations"
    :branef-workspace="branefWorkspace"
    :conversation-total="workspaceTotal"
    :channels="channelFilterOptions"
    :assignees="assigneeFilterOptions"
    :shared-open-key="sharedOpenKey"
    :can-filter-handling="canFilterHandling"
    :handling-filter="handlingFilter"
    :assignee-filter="assigneeFilter"
    :statuses="statusFilterOptions"
    :status-filter="statusFilter"
    :channel-filter="channelFilter"
    :current-call-id="currentCallId"
    :current-conversation-id="currentConversationId"
    :inbox-for="inboxFor"
    :context="contactCenterContext"
    :loading="isCurrentListLoading"
    :ready="!isInitializing"
    :restoring-window="restoringWindow"
    :softphone-access="hasSoftphoneAccess"
    :voice-error="voiceError"
    :conversation-error="channelFilter !== 'voice' && conversationError"
    :can-load-more="canLoadMore"
    @open-scope="openScope"
    @open-queue="openQueue"
    @select-call="openVoiceCall"
    @select-conversation="openConversation"
    @channel-change="setChannelFilter"
    @assignee-change="setAssigneeFilter"
    @status-change="setStatusFilter"
    @handling-change="setHandlingFilter"
    @load-more="loadMore"
    @refresh="fetchVoiceCalls"
    @retry-conversations="fetchConversations({ reset: true })"
  />
</template>
