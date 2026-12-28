<script setup>
import { ref, computed, nextTick, watch } from 'vue';
import { useAlert } from 'dashboard/composables';
import { useToggle } from '@vueuse/core';
import { useI18n } from 'vue-i18n';
import { useMapGetter, useStore } from 'dashboard/composables/store';
import { useEmitter } from 'dashboard/composables/emitter';
import { useKeyboardEvents } from 'dashboard/composables/useKeyboardEvents';
import { useConversationRequiredAttributes } from 'dashboard/composables/useConversationRequiredAttributes';

import WootDropdownItem from 'shared/components/ui/dropdown/DropdownItem.vue';
import WootDropdownMenu from 'shared/components/ui/dropdown/DropdownMenu.vue';
import wootConstants from 'dashboard/constants/globals';
import {
  CMD_REOPEN_CONVERSATION,
  CMD_RESOLVE_CONVERSATION,
} from 'dashboard/helper/commandbar/events';

import ButtonGroup from 'dashboard/components-next/buttonGroup/ButtonGroup.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import BranefCategoryPicker from './BranefCategoryPicker.vue';
import ConversationResolveAttributesModal from 'dashboard/components-next/ConversationWorkflow/ConversationResolveAttributesModal.vue';
import ConversationApi from 'dashboard/api/inbox/conversation';

const props = defineProps({
  requestClosing: { type: Function, default: null },
  prominent: { type: Boolean, default: false },
  hideAdditionalActions: { type: Boolean, default: false },
});

const store = useStore();
const currentChat = useMapGetter('getSelectedChat');
const currentAccountId = useMapGetter('getCurrentAccountId');
const { t } = useI18n();
const { checkMissingAttributes } = useConversationRequiredAttributes();

const arrowDownButtonRef = ref(null);
const isLoading = ref(false);
const resolveAttributesModalRef = ref(null);
const branefDraft = ref(null);
const branefDialog = ref(null);
const branefRoute = ref('');
const requesterEmail = ref('');
const branefIntent = ref('resolve');
const branefSubject = ref('');
const branefSolution = ref('');
const escalationGroup = ref(null);
const showQueue = computed(
  () =>
    branefIntent.value === 'plan' &&
    branefDraft.value?.escalation_groups?.length
);
const selectedRoute = computed(() =>
  branefRoute.value === ''
    ? null
    : branefDraft.value?.routes?.find(
        item => item.index === Number(branefRoute.value)
      )
);
watch(selectedRoute, (next, previous) => {
  if (
    !branefSubject.value ||
    branefSubject.value === previous?.facets?.subject
  ) {
    branefSubject.value = next?.facets?.subject || '';
  }
});
const needsEmail = computed(
  () =>
    branefDraft.value?.requires_requester &&
    !branefDraft.value?.requester_locked &&
    (branefIntent.value === 'plan' || !selectedRoute.value?.email_optional)
);
const incident = computed(
  () => selectedRoute.value?.selectors?.reason === 'bug'
);
const bugTemplate = computed(() => {
  if (branefIntent.value !== 'plan' || !incident.value) return '';
  const key =
    selectedRoute.value.selectors.system === 'pgcp' ? 'BUG_PGCP' : 'BUG_VISA';
  return t('CONVERSATION.BRANEF_RESOLUTION.' + key);
});
const untouchedScript = computed(
  () =>
    !!bugTemplate.value &&
    (!branefSolution.value.trim() ||
      branefSolution.value.trim() === bugTemplate.value.trim())
);
const entityLabel = computed(() => {
  const { facets, entity_id: id } = selectedRoute.value || {};
  return [facets?.system, facets?.location, id && '#' + id]
    .filter(Boolean)
    .join(' · ');
});
const priorityLabel = computed(() => {
  const priority = selectedRoute.value?.priority;
  return priority
    ? t('CONVERSATION.BRANEF_RESOLUTION.PRIORITIES.' + priority)
    : t('CONVERSATION.BRANEF_RESOLUTION.GLPI_DEFAULT');
});
watch(bugTemplate, (next, previous) => {
  if (!branefSolution.value || branefSolution.value === previous) {
    branefSolution.value = next;
  }
});
const branefTitle = computed(() =>
  branefIntent.value === 'plan'
    ? t('CONVERSATION.BRANEF_RESOLUTION.TITLE_PLAN')
    : t('CONVERSATION.BRANEF_RESOLUTION.TITLE_SOLVE')
);
const branefActionLabel = computed(() =>
  branefIntent.value === 'plan'
    ? t('CONVERSATION.BRANEF_RESOLUTION.OPEN_TICKET')
    : t('CONVERSATION.HEADER.RESOLVE_ACTION')
);

const [showActionsDropdown, toggleDropdown] = useToggle();
const closeDropdown = () => toggleDropdown(false);
const openDropdown = () => toggleDropdown(true);

const selectionKey = computed(() =>
  [
    currentAccountId.value,
    currentChat.value.account_id,
    currentChat.value.inbox_id,
    currentChat.value.id,
  ].join(':')
);
const selectionInAccount = computed(
  () =>
    Boolean(currentAccountId.value && currentChat.value.account_id) &&
    String(currentChat.value.account_id) === String(currentAccountId.value)
);
const resolutionEnabled = computed(
  () =>
    currentChat.value.branef_resolution_enabled ??
    currentChat.value.branef_resolution?.enabled
);
let detailRequest;
const loadResolutionContext = () => {
  if (detailRequest?.key === selectionKey.value) return detailRequest.promise;
  const key = selectionKey.value;
  const promise = store
    .dispatch('getConversation', currentChat.value.id)
    .finally(() => {
      if (detailRequest?.promise === promise) detailRequest = null;
    });
  detailRequest = { key, promise };
  return promise;
};

watch(
  () =>
    selectionInAccount.value &&
    currentChat.value.id &&
    resolutionEnabled.value !== false &&
    !currentChat.value.branef_resolution &&
    selectionKey.value,
  key => {
    if (key) loadResolutionContext();
  },
  { immediate: true }
);

watch(selectionKey, () => {
  if (branefDialog.value?.open) branefDialog.value.close();
  branefDraft.value = null;
});

const isOpen = computed(
  () => currentChat.value.status === wootConstants.STATUS_TYPE.OPEN
);
const isPending = computed(
  () => currentChat.value.status === wootConstants.STATUS_TYPE.PENDING
);
const isResolved = computed(
  () => currentChat.value.status === wootConstants.STATUS_TYPE.RESOLVED
);
const isSnoozed = computed(
  () => currentChat.value.status === wootConstants.STATUS_TYPE.SNOOZED
);

const showAdditionalActions = computed(
  () => !props.hideAdditionalActions && !isPending.value && !isSnoozed.value
);

const showOpenButton = computed(() => {
  return isPending.value || isSnoozed.value;
});

const getConversationParams = () => {
  const allConversations = document.querySelectorAll(
    '.conversations-list .conversation'
  );

  const activeConversation = document.querySelector(
    'div.conversations-list div.conversation.active'
  );
  const activeConversationIndex = [...allConversations].indexOf(
    activeConversation
  );
  const lastConversationIndex = allConversations.length - 1;

  return {
    all: allConversations,
    activeIndex: activeConversationIndex,
    lastIndex: lastConversationIndex,
  };
};

const openSnoozeModal = () => {
  const ninja = document.querySelector('ninja-keys');
  ninja.open({ parent: 'snooze_conversation' });
};

const toggleStatus = (status, snoozedUntil, customAttributes = null) => {
  if (!currentChat.value.id || !selectionInAccount.value) return;
  closeDropdown();
  isLoading.value = true;

  const payload = {
    conversationId: currentChat.value.id,
    status,
    snoozedUntil,
  };

  if (customAttributes) {
    payload.customAttributes = customAttributes;
  }

  store.dispatch('toggleStatus', payload).then(() => {
    useAlert(t('CONVERSATION.CHANGE_STATUS'));
    isLoading.value = false;
  });
};

const handleResolveWithAttributes = ({ attributes, context }) => {
  if (context) {
    const currentCustomAttributes = currentChat.value.custom_attributes || {};
    const mergedAttributes = { ...currentCustomAttributes, ...attributes };
    toggleStatus(
      wootConstants.STATUS_TYPE.RESOLVED,
      context.snoozedUntil,
      mergedAttributes
    );
  }
};

const onCmdOpenConversation = () => {
  toggleStatus(wootConstants.STATUS_TYPE.OPEN);
};

const branefErrorMessage = (error, intent, preview = false) => {
  if ([401, 403].includes(error?.response?.status)) {
    return t('CONVERSATION.BRANEF_RESOLUTION.ACCESS_DENIED');
  }
  const reason = error?.response?.data?.error;
  if (reason === 'n3_pending')
    return t('CONVERSATION.BRANEF_RESOLUTION.N3_WAIT');
  if (reason === 'ticket_delivery_pending') {
    return t('CONVERSATION.BRANEF_RESOLUTION.PENDING_REVIEW');
  }
  if (preview) {
    return intent === 'plan'
      ? t('CONVERSATION.BRANEF_RESOLUTION.OPEN_PREVIEW_ERROR')
      : t('CONVERSATION.BRANEF_RESOLUTION.RESOLVE_PREVIEW_ERROR');
  }
  return intent === 'plan'
    ? t('CONVERSATION.BRANEF_RESOLUTION.OPEN_ERROR')
    : t('CONVERSATION.BRANEF_RESOLUTION.ERROR');
};

const formIssue = computed(() => {
  const draft = branefDraft.value;
  if (!draft || draft.finish_reopened) return '';
  if (!draft.linked && branefRoute.value === '') {
    return t('CONVERSATION.BRANEF_RESOLUTION.SELECT');
  }
  if (needsEmail.value && !requesterEmail.value.trim()) {
    return t('CONVERSATION.BRANEF_RESOLUTION.EMAIL_REQUIRED');
  }
  if (showQueue.value && !escalationGroup.value) {
    return t('CONVERSATION.BRANEF_RESOLUTION.ESCALATE');
  }
  if (!branefSubject.value.trim()) {
    return t('CONVERSATION.BRANEF_RESOLUTION.SUBJECT_REQUIRED');
  }
  return untouchedScript.value
    ? t('CONVERSATION.BRANEF_RESOLUTION.BUG_HINT')
    : '';
});

const submitBranefResolution = async draft => {
  if (
    isLoading.value ||
    selectionKey.value !== draft.selectionKey ||
    formIssue.value
  )
    return;
  isLoading.value = true;
  try {
    const { data } = await ConversationApi.branefResolution(
      draft.conversationId,
      draft.finish_reopened
        ? { intent: 'finish_reopened', protocol: draft.protocol }
        : {
            configuration_id: draft.configuration_id,
            protocol: draft.protocol,
            requester_email: requesterEmail.value,
            ...(showQueue.value
              ? { escalation_group_id: escalationGroup.value }
              : {}),
            route_index: branefRoute.value,
            subject: branefSubject.value,
            solution: branefSolution.value,
            intent: branefIntent.value,
          }
    );
    if (selectionKey.value !== draft.selectionKey) return;
    store.commit('CHANGE_CONVERSATION_STATUS', {
      conversationId: draft.conversationId,
      status: data.current_status,
      snoozedUntil: null,
    });
    branefDialog.value?.close();
    branefDraft.value = null;
    const args = { protocol: data.protocol };
    if (draft.finish_reopened) {
      useAlert(t('CONVERSATION.BRANEF_RESOLUTION.FINISHED', args));
    } else {
      useAlert(
        branefIntent.value === 'plan'
          ? t('CONVERSATION.BRANEF_RESOLUTION.OPEN_REGISTERED', args)
          : t('CONVERSATION.BRANEF_RESOLUTION.REGISTERED', args)
      );
    }
  } catch (error) {
    if (selectionKey.value !== draft.selectionKey) return;
    const stale = error.response?.data?.error === 'conversation_changed';
    if (stale) branefDialog.value?.close();
    useAlert(
      stale
        ? t('CONVERSATION.BRANEF_RESOLUTION.STALE')
        : branefErrorMessage(error, branefIntent.value)
    );
  } finally {
    isLoading.value = false;
  }
};

const onCmdResolveBranef = async (intent = 'resolve') => {
  if (isLoading.value) return false;
  const conversationId = currentChat.value.id;
  const key = selectionKey.value;
  isLoading.value = true;
  try {
    const { data } = await ConversationApi.branefResolution(conversationId);
    if (selectionKey.value !== key) return false;
    if (data.enabled) {
      const draft = { ...data, conversationId, selectionKey: key };
      branefRoute.value = data.route_index ?? '';
      requesterEmail.value = data.requester_email || '';
      branefSubject.value = data.subject || '';
      branefSolution.value = '';
      escalationGroup.value = data.escalation_groups?.[0]?.id ?? null;
      branefIntent.value = data.finish_reopened ? 'finish_reopened' : intent;
      branefDraft.value = draft;
      branefSolution.value = bugTemplate.value;
      await nextTick();
      if (selectionKey.value === key) branefDialog.value?.showModal();
      return false;
    }
  } catch (error) {
    if (selectionKey.value === key)
      useAlert(branefErrorMessage(error, intent, true));
    return false;
  } finally {
    isLoading.value = false;
  }
  return false;
};

const onCmdOpenBranefTicket = () => {
  if (
    !selectionInAccount.value ||
    !isOpen.value ||
    resolutionEnabled.value !== true
  )
    return false;
  return onCmdResolveBranef('plan');
};

const onCmdResolveConversation = async () => {
  if (!currentChat.value.id || !selectionInAccount.value || isLoading.value)
    return false;
  const key = selectionKey.value;
  if (resolutionEnabled.value == null) {
    await loadResolutionContext();
    if (selectionKey.value !== key) return false;
  }
  if (resolutionEnabled.value === true) {
    return onCmdResolveBranef();
  }
  if (resolutionEnabled.value !== false) {
    useAlert(t('CONVERSATION.BRANEF_RESOLUTION.ERROR'));
    return false;
  }
  if (props.requestClosing) {
    props.requestClosing();
    return false;
  }
  const currentCustomAttributes = currentChat.value.custom_attributes || {};
  const { hasMissing, missing } = checkMissingAttributes(
    currentCustomAttributes
  );

  if (hasMissing) {
    const conversationContext = {
      id: currentChat.value.id,
      snoozedUntil: null,
    };
    resolveAttributesModalRef.value?.open(
      missing,
      currentCustomAttributes,
      conversationContext
    );
  } else {
    toggleStatus(wootConstants.STATUS_TYPE.RESOLVED);
    return true;
  }
  return false;
};

const keyboardEvents = {
  'Alt+KeyM': {
    action: () => arrowDownButtonRef.value?.$el.click(),
    allowOnFocusedInput: true,
  },
  'Alt+KeyE': {
    action: async () => {
      onCmdResolveConversation();
    },
  },
  '$mod+Alt+KeyE': {
    action: async event => {
      const { all, activeIndex, lastIndex } = getConversationParams();
      event.preventDefault();
      if (!(await onCmdResolveConversation())) return;

      if (activeIndex < lastIndex) {
        all[activeIndex + 1].click();
      } else if (all.length > 1) {
        all[0].click();
        document.querySelector('.conversations-list').scrollTop = 0;
      }
      event.preventDefault();
    },
  },
};

useKeyboardEvents(keyboardEvents);

useEmitter(CMD_REOPEN_CONVERSATION, onCmdOpenConversation);
useEmitter(CMD_RESOLVE_CONVERSATION, onCmdResolveConversation);
</script>

<template>
  <div class="flex relative justify-end items-center resolve-actions">
    <span
      v-if="
        selectionInAccount &&
        resolutionEnabled &&
        currentChat.branef_resolution?.protocol
      "
      class="me-2 inline-flex flex-wrap items-center gap-x-1 rounded-md bg-n-alpha-1 px-2 py-1 text-xs text-n-slate-12"
    >
      <strong class="select-all whitespace-nowrap">
        {{
          t('CONVERSATION.BRANEF_RESOLUTION.PROTOCOL', {
            protocol: currentChat.branef_resolution.protocol,
          })
        }}
      </strong>
      <template v-if="currentChat.branef_resolution.state === 'confirmed'">
        · {{ t('CONVERSATION.BRANEF_RESOLUTION.TICKET') }}
        <span v-if="currentChat.branef_resolution.remote_id">
          #{{ currentChat.branef_resolution.remote_id }}
        </span>
        <span v-if="currentChat.branef_resolution.n3_waiting">
          {{ t('CONVERSATION.BRANEF_RESOLUTION.N3_WAIT') }}
        </span>
      </template>
      <template
        v-else-if="currentChat.branef_resolution.state === 'needs_attention'"
      >
        · {{ t('CONVERSATION.BRANEF_RESOLUTION.PENDING_REVIEW') }}
        <span v-if="currentChat.branef_resolution.remote_id">
          #{{ currentChat.branef_resolution.remote_id }}
        </span>
      </template>
    </span>
    <span
      v-if="isSnoozed && selectionInAccount && resolutionEnabled"
      class="me-2 rounded-md bg-n-amber-3 px-2 py-1 text-xs font-medium text-n-amber-12"
    >
      {{ t('CONVERSATION.BRANEF_RESOLUTION.WAITING') }}
    </span>
    <ButtonGroup
      class="flex-shrink-0 rounded-lg shadow outline-1 outline"
      :class="!showOpenButton ? 'outline-n-container' : 'outline-transparent'"
    >
      <Button
        v-if="isOpen"
        :label="t('CONVERSATION.HEADER.RESOLVE_ACTION')"
        size="sm"
        :color="prominent ? 'teal' : 'slate'"
        no-animation
        class="ltr:rounded-r-none rtl:rounded-l-none !outline-0"
        :disabled="
          !selectionInAccount || currentChat.branef_resolution?.n3_waiting
        "
        :is-loading="isLoading"
        @click="onCmdResolveConversation"
      />
      <Button
        v-else-if="isResolved"
        :label="t('CONVERSATION.HEADER.REOPEN_ACTION')"
        size="sm"
        :color="prominent ? 'teal' : 'slate'"
        no-animation
        class="ltr:rounded-r-none rtl:rounded-l-none !outline-0"
        :disabled="!selectionInAccount"
        :is-loading="isLoading"
        @click="onCmdOpenConversation"
      />
      <Button
        v-else-if="showOpenButton"
        :label="t('CONVERSATION.HEADER.OPEN_ACTION')"
        size="sm"
        :color="prominent ? 'teal' : 'slate'"
        no-animation
        :disabled="!selectionInAccount"
        :is-loading="isLoading"
        @click="onCmdOpenConversation"
      />
      <Button
        v-if="showAdditionalActions"
        ref="arrowDownButtonRef"
        icon="i-lucide-chevron-down"
        :disabled="isLoading || !selectionInAccount"
        size="sm"
        no-animation
        class="ltr:rounded-l-none rtl:rounded-r-none !outline-0"
        color="slate"
        trailing-icon
        @click="openDropdown"
      />
    </ButtonGroup>
    <Button
      v-if="
        isOpen &&
        selectionInAccount &&
        resolutionEnabled &&
        !currentChat.branef_resolution?.escalated &&
        !currentChat.branef_resolution?.remote_id
      "
      class="ms-2"
      size="sm"
      color="blue"
      icon="i-lucide-ticket-plus"
      :label="t('CONVERSATION.BRANEF_RESOLUTION.OPEN_TICKET')"
      :disabled="isLoading"
      @click="onCmdOpenBranefTicket"
    />
    <div
      v-if="showActionsDropdown"
      v-on-clickaway="closeDropdown"
      class="border rounded-lg shadow-lg border-n-strong dark:border-n-strong box-content p-2 w-fit z-10 bg-n-alpha-3 backdrop-blur-[100px] absolute block left-auto top-full mt-0.5 start-0 xl:start-auto xl:end-0 max-w-[12.5rem] min-w-[9.75rem] [&_ul>li]:mb-0"
    >
      <WootDropdownMenu class="mb-0">
        <WootDropdownItem v-if="!isPending">
          <Button
            :label="t('CONVERSATION.RESOLVE_DROPDOWN.SNOOZE_UNTIL')"
            ghost
            slate
            sm
            start
            icon="i-lucide-alarm-clock-minus"
            class="w-full"
            @click="() => openSnoozeModal()"
          />
        </WootDropdownItem>
        <WootDropdownItem v-if="!isPending">
          <Button
            :label="t('CONVERSATION.RESOLVE_DROPDOWN.MARK_PENDING')"
            ghost
            slate
            sm
            start
            icon="i-lucide-circle-dot-dashed"
            class="w-full"
            @click="() => toggleStatus(wootConstants.STATUS_TYPE.PENDING)"
          />
        </WootDropdownItem>
      </WootDropdownMenu>
    </div>
    <ConversationResolveAttributesModal
      ref="resolveAttributesModalRef"
      @submit="handleResolveWithAttributes"
    />
    <dialog
      ref="branefDialog"
      class="max-h-[85vh] w-full max-w-3xl overflow-y-auto rounded-xl bg-n-solid-1 p-6 text-n-slate-12 backdrop:bg-black/40"
      aria-labelledby="branef-resolution-title"
    >
      <form
        v-if="branefDraft"
        class="flex flex-col gap-4"
        @submit.prevent="submitBranefResolution(branefDraft)"
      >
        <template v-if="branefDraft.finish_reopened">
          <h2 id="branef-resolution-title" class="text-lg font-semibold">
            {{ t('CONVERSATION.BRANEF_RESOLUTION.REOPENED_TITLE') }}
          </h2>
          <p>
            {{
              t('CONVERSATION.BRANEF_RESOLUTION.REOPENED_NOTICE', {
                protocol: branefDraft.protocol,
                ticket: branefDraft.remote_id,
              })
            }}
          </p>
        </template>
        <template v-else>
          <h2 id="branef-resolution-title" class="text-lg font-semibold">
            {{ branefTitle }}
          </h2>
          <p v-if="branefDraft.protocol" class="font-medium">
            {{ branefDraft.protocol }}
          </p>
          <p v-if="branefDraft.requester_document" class="font-medium">
            {{ branefDraft.requester_document }}
          </p>
          <label
            v-if="branefDraft.requires_requester"
            class="flex flex-col gap-1"
          >
            {{ t('CONVERSATION.BRANEF_RESOLUTION.REQUESTER_EMAIL') }}
            <span v-if="needsEmail" aria-hidden="true">*</span>
            <input
              v-model.trim="requesterEmail"
              type="email"
              maxlength="254"
              :required="needsEmail"
              :readonly="branefDraft.requester_locked"
            />
          </label>
          <div
            v-if="showQueue"
            class="flex flex-wrap justify-between gap-2 rounded-lg bg-n-blue-2 p-3"
          >
            <strong>{{
              t('CONVERSATION.BRANEF_RESOLUTION.ASSIGNED_QUEUE')
            }}</strong>
            <span>{{ branefDraft.escalation_groups[0].name }}</span>
            <span>{{ t('CONVERSATION.BRANEF_RESOLUTION.OPENING_DATE') }}</span>
          </div>
          <div
            v-if="!branefDraft.linked || branefDraft.routes.length"
            role="group"
            aria-labelledby="branef-resolution-category"
            class="flex flex-col gap-1"
          >
            <span id="branef-resolution-category">
              {{ t('CONVERSATION.BRANEF_RESOLUTION.CATEGORY') }}
            </span>
            <BranefCategoryPicker
              v-model="branefRoute"
              :routes="branefDraft.routes"
              :context="branefDraft.category_context"
              :disabled="branefDraft.linked"
            />
          </div>
          <div
            v-if="showQueue && selectedRoute"
            class="flex flex-wrap gap-3 rounded-lg border border-n-strong p-3"
            aria-live="polite"
          >
            <span>{{ t('CONVERSATION.BRANEF_RESOLUTION.ENTITY') }}</span>
            <strong>{{ entityLabel }}</strong>
            <strong>{{
              t(
                incident
                  ? 'CONVERSATION.BRANEF_RESOLUTION.INCIDENT'
                  : 'CONVERSATION.BRANEF_RESOLUTION.REQUEST'
              )
            }}</strong>
            <span>{{ t('CONVERSATION.BRANEF_RESOLUTION.PRIORITY') }}</span>
            <strong>{{ priorityLabel }}</strong>
          </div>
          <label class="flex flex-col gap-1">
            {{ t('CONVERSATION.BRANEF_RESOLUTION.SUBJECT') }}
            <input
              v-model.trim="branefSubject"
              maxlength="200"
              required
              class="w-full rounded-lg border border-n-strong bg-n-solid-1 px-3 py-2 text-n-slate-12"
              :placeholder="t('CONVERSATION.BRANEF_RESOLUTION.SUBJECT_HINT')"
            />
          </label>
          <label class="flex flex-col gap-1">
            {{
              t(
                branefIntent === 'plan'
                  ? 'CONVERSATION.BRANEF_RESOLUTION.DESCRIPTION'
                  : 'CONVERSATION.BRANEF_RESOLUTION.SOLUTION'
              )
            }}
            <small v-if="bugTemplate">{{
              t('CONVERSATION.BRANEF_RESOLUTION.BUG_HINT')
            }}</small>
            <textarea
              v-model="branefSolution"
              maxlength="2000"
              :rows="bugTemplate ? 11 : 2"
              :required="!!bugTemplate"
            />
          </label>
        </template>
        <p v-if="formIssue" role="status" class="text-sm text-n-slate-11">
          {{ formIssue }}
        </p>
        <div class="flex justify-end gap-2">
          <Button
            type="button"
            variant="ghost"
            :label="t('CONVERSATION.BRANEF_RESOLUTION.CANCEL')"
            @click="branefDialog?.close()"
          />
          <Button
            type="submit"
            :label="
              branefDraft.finish_reopened
                ? t('CONVERSATION.BRANEF_RESOLUTION.FINISH_ONLY')
                : branefActionLabel
            "
            :disabled="!!formIssue || isLoading"
            :is-loading="isLoading"
          />
        </div>
      </form>
    </dialog>
  </div>
</template>
