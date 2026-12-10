import { mount, enableAutoUnmount } from '@vue/test-utils';
import { afterEach, expect, it } from 'vitest';
import BranefCategoryPicker from './BranefCategoryPicker.vue';

enableAutoUnmount(afterEach);
const routes = [
  {
    index: 11,
    label: 'SIVISA+ · Maringá · Dúvida · Acesso',
    selectors: { system: 'sivisa', location: 'maringa', reason: 'question' },
    facets: { system: 'SIVISA+', location: 'Maringá', reason: 'Dúvida' },
  },
  {
    index: 27,
    label: 'SIVISA+ · Alagoinhas · BUG · Cadastro',
    selectors: { system: 'sivisa', location: 'alagoinhas', reason: 'bug' },
    facets: {
      system: 'SIVISA+',
      location: 'Alagoinhas',
      reason: 'Erro no sistema',
    },
  },
  {
    index: 55,
    label: 'PGCP · Bahia · Dúvida · Acesso',
    selectors: { system: 'pgcp', location: 'bahia', reason: 'question' },
    facets: { system: 'PGCP', location: 'Bahia', reason: 'Dúvida' },
  },
];

it('filters locations from the selected system and preserves the original route index', async () => {
  const wrapper = mount(BranefCategoryPicker, {
    props: { routes, modelValue: '' },
  });
  const system = wrapper.get('[data-testid="category-system"]');
  await system.setValue('sivisa');
  const location = wrapper.get('[data-testid="category-location"]');
  expect(location.findAll('option').map(option => option.text())).not.toContain(
    'Bahia'
  );
  await location.setValue('alagoinhas');
  const combo = wrapper.getComponent({ name: 'ComboBox' });
  expect(combo.props('options')).toEqual([
    { value: 27, label: routes[1].label },
  ]);
  combo.vm.$emit('update:modelValue', 27);
  expect(wrapper.emitted('update:modelValue').at(-1)).toEqual([27]);
});

it('clears an incompatible category when the system changes', async () => {
  const wrapper = mount(BranefCategoryPicker, {
    props: { routes, modelValue: 11 },
  });
  await wrapper.get('[data-testid="category-system"]').setValue('pgcp');
  expect(wrapper.emitted('update:modelValue').at(-1)).toEqual(['']);
  const combo = wrapper.getComponent({ name: 'ComboBox' });
  expect(combo.props('options').map(option => option.value)).toEqual([55]);
});

it('finds categories by multiple words without requiring accents or their original order', async () => {
  const wrapper = mount(BranefCategoryPicker, {
    props: { routes, modelValue: '' },
  });
  const combo = wrapper.getComponent({ name: 'ComboBox' });
  combo.vm.$emit('search', 'acesso maringa');
  await wrapper.vm.$nextTick();
  expect(combo.props('options').map(option => option.value)).toEqual([11]);
});
