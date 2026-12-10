<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  routes: { type: Array, required: true },
  modelValue: { type: [Number, String], default: '' },
  disabled: { type: Boolean, default: false },
  context: { type: Object, default: null },
});
const emit = defineEmits(['update:modelValue']);
const { t } = useI18n();
const filterLabels = computed(() => ({
  system: t('CONVERSATION.BRANEF_RESOLUTION.FILTER_SYSTEM'),
  location: t('CONVERSATION.BRANEF_RESOLUTION.FILTER_LOCATION'),
  profile: t('CONVERSATION.BRANEF_RESOLUTION.FILTER_PROFILE'),
  reason: t('CONVERSATION.BRANEF_RESOLUTION.FILTER_REASON'),
  subject: t('CONVERSATION.BRANEF_RESOLUTION.FILTER_SUBJECT'),
  severity: t('CONVERSATION.BRANEF_RESOLUTION.FILTER_SEVERITY'),
}));
const fields = [
  'system',
  'location',
  'profile',
  'reason',
  'subject',
  'severity',
];
const filters = ref({ ...props.context });
const search = ref('');
const normalize = value =>
  value
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
const matches = (route, keys = fields) =>
  keys.every(
    key => !filters.value[key] || route.selectors?.[key] === filters.value[key]
  );
const visibleRoutes = computed(() =>
  props.routes.filter(route => matches(route))
);
const options = computed(() =>
  visibleRoutes.value
    .filter(route =>
      normalize(search.value)
        .split(/\s+/)
        .every(word => normalize(route.label).includes(word))
    )
    .map(route => ({ value: route.index, label: route.label }))
);
const facets = computed(() =>
  fields
    .map((key, index) => {
      const values = new Map();
      props.routes
        .filter(route => matches(route, fields.slice(0, index)))
        .forEach(route => {
          const code = route.selectors?.[key];
          if (code) values.set(code, route.facets?.[key] || code);
        });
      return {
        key,
        values: [...values].map(([value, label]) => ({ value, label })),
      };
    })
    .filter(facet => facet.values.length)
);
const changeFilter = (key, value) => {
  search.value = '';
  const index = fields.indexOf(key);
  filters.value = {
    ...Object.fromEntries(
      fields.slice(0, index).map(field => [field, filters.value[field]])
    ),
    [key]: value,
  };
  if (!visibleRoutes.value.some(route => route.index === props.modelValue))
    emit('update:modelValue', '');
};
const clearFilters = () => {
  filters.value = {};
  search.value = '';
  emit('update:modelValue', '');
};
watch(
  () => props.modelValue,
  value => {
    const selected = props.routes.find(route => route.index === value);
    if (selected?.selectors) filters.value = { ...selected.selectors };
  },
  { immediate: true }
);
</script>

<template>
  <div class="flex flex-col gap-3">
    <Button
      v-if="!disabled && Object.values(filters).some(Boolean)"
      type="button"
      variant="ghost"
      size="sm"
      class="self-end"
      :label="t('CONVERSATION.BRANEF_RESOLUTION.CLEAR_FILTERS')"
      @click="clearFilters"
    />
    <div
      v-if="facets.length && !disabled"
      class="grid grid-cols-1 gap-3 sm:grid-cols-2"
    >
      <label
        v-for="facet in facets"
        :key="facet.key"
        class="flex flex-col gap-1 text-sm"
      >
        {{ filterLabels[facet.key] }}
        <select
          :data-testid="`category-${facet.key}`"
          :value="filters[facet.key] || ''"
          class="mb-0 rounded-lg border border-n-strong bg-n-solid-1 px-3 py-2 text-n-slate-12"
          @change="changeFilter(facet.key, $event.target.value)"
        >
          <option value="">
            {{ t('CONVERSATION.BRANEF_RESOLUTION.ALL_OPTIONS') }}
          </option>
          <option
            v-for="option in facet.values"
            :key="option.value"
            :value="option.value"
          >
            {{ option.label }}
          </option>
        </select>
      </label>
    </div>
    <ComboBox
      :model-value="modelValue"
      :options="options"
      :disabled="disabled"
      :placeholder="t('CONVERSATION.BRANEF_RESOLUTION.SELECT')"
      :search-placeholder="t('CONVERSATION.BRANEF_RESOLUTION.SEARCH_CATEGORY')"
      use-api-results
      @search="search = $event"
      @update:model-value="emit('update:modelValue', $event)"
      @keydown.enter="
        $event.target.type === 'search' && $event.preventDefault()
      "
    />
  </div>
</template>
