import { mount } from '@vue/test-utils';
import ResizableEditorWrapper from './ResizableEditorWrapper.vue';

it('keeps a compact BRANEF composer expandable and resets when changing accounts', async () => {
  const wrapper = mount(ResizableEditorWrapper, {
    props: { containerHeight: 700, compact: true },
  });
  const height = () =>
    wrapper.element.style.getPropertyValue('--editor-height');
  expect(height()).toBe('56px');
  await wrapper
    .get('[role="separator"]')
    .trigger('keydown', { key: 'ArrowUp' });
  expect(height()).toBe('72px');
  await wrapper.get('[role="separator"]').trigger('keydown', { key: 'Home' });
  expect(height()).toBe('44px');
  wrapper.vm.toggleEditorExpand();
  await wrapper.vm.$nextTick();
  expect(parseInt(height(), 10)).toBeGreaterThan(120);
  wrapper.vm.resetEditorHeight();
  await wrapper.vm.$nextTick();
  expect(height()).toBe('56px');
  await wrapper.setProps({ compact: false });
  expect(height()).toBe('120px');
  wrapper.unmount();
});
