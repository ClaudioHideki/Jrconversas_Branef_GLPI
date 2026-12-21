import { mount } from '@vue/test-utils';
import GlpiFilters from './GlpiFilters.vue';

describe('applied GLPI filters', () => {
  it.each([
    [' #7918 ', '7918'],
    ['GLPI #7918', '7918'],
    ['glpi 7918', '7918'],
    ['JRC-33-1032', 'JRC-33-1032'],
    ['Texto #7918', 'Texto #7918'],
  ])(
    'applies the pasted ticket reference %s with its other filters',
    async (search, expected) => {
      const wrapper = mount(GlpiFilters, {
        global: { stubs: { GlpiLookup: true } },
        props: { initialFilters: { agent_id: '77', status: '4' } },
      });
      await wrapper.get('[aria-expanded]').trigger('click');
      await wrapper.get('input[maxlength]').setValue(search);
      await wrapper.get('form').trigger('submit');
      expect(wrapper.emitted('apply').at(-1)[0]).toEqual({
        search: expected,
        agent_id: '77',
        status: '4',
      });
      expect(wrapper.get('[data-filter="search"]').text()).toContain(expected);
    }
  );

  it('retains the selected agent name on the chip and sends the GLPI id', async () => {
    const wrapper = mount(GlpiFilters, {
      global: { stubs: { GlpiLookup: true } },
    });
    await wrapper.get('[aria-expanded]').trigger('click');
    const lookup = wrapper.getComponent({ name: 'GlpiLookup' });
    lookup.vm.$emit('update:modelValue', '77');
    lookup.vm.$emit('selected', '77', 'Agente Exemplo');
    await wrapper.get('form').trigger('submit');
    expect(wrapper.emitted('apply').at(-1)[0]).toEqual({ agent_id: '77' });
    expect(wrapper.get('[data-filter="agent_id"]').text()).toContain(
      'Agente Exemplo'
    );
  });

  it('applies, removes and clears actual query parameters rather than only hiding chips', async () => {
    const wrapper = mount(GlpiFilters, {
      global: { stubs: { GlpiLookup: true } },
      props: { initialFilters: { search: '6693', status: '4' } },
    });
    const toggle = wrapper.get('[aria-expanded]');
    expect(toggle.attributes('aria-expanded')).toBe('false');
    await toggle.trigger('click');
    expect(toggle.attributes('aria-expanded')).toBe('true');
    expect(wrapper.find('input[maxlength]').element.value).toBe('6693');
    await wrapper.find('form').trigger('submit');
    expect(wrapper.emitted('apply').at(-1)[0]).toEqual({
      search: '6693',
      status: '4',
    });
    await wrapper.find('[data-filter="status"]').trigger('click');
    expect(wrapper.emitted('apply').at(-1)[0]).toEqual({ search: '6693' });
    await toggle.trigger('click');
    await wrapper.find('[data-testid="clear-filters"]').trigger('click');
    expect(wrapper.emitted('apply').at(-1)[0]).toEqual({});
  });
});
