import { mount } from '@vue/test-utils';
import { describe, expect, it, vi } from 'vitest';
import BranefHandlingBadge from './BranefHandlingBadge.vue';

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));

describe('visible Branef handler', () => {
  it('updates the visible label and icon from bot to a human without changing the conversation', async () => {
    const chat = {
      branef_resolution_enabled: true,
      status: 'pending',
      meta: {},
    };
    const wrapper = mount(BranefHandlingBadge, { props: { chat } });
    expect(wrapper.get('[data-branef-handling="bot"]').text()).toContain(
      'HANDLING.BOT'
    );
    expect(wrapper.find('.i-lucide-bot').exists()).toBe(true);
    await wrapper.setProps({
      chat: {
        ...chat,
        status: 'open',
        meta: {
          assignee_type: 'User',
          assignee: { id: 7, name: 'Agente de teste' },
        },
      },
    });
    expect(wrapper.find('[data-branef-handling="bot"]').exists()).toBe(false);
    expect(wrapper.get('[data-branef-handling="human"]').text()).toContain(
      'HANDLING.HUMAN'
    );
    expect(wrapper.find('.i-lucide-user-round').exists()).toBe(true);
    expect(wrapper.text()).toContain('Agente de teste');
    const badge = wrapper.get('[data-branef-handling="human"]');
    expect(badge.classes()).toContain('flex-wrap');
    const agent = badge.get('[title="Agente de teste"]');
    expect(agent.classes()).toContain('break-words');
    expect(agent.classes()).not.toContain('truncate');
    expect(wrapper.text()).toContain('HANDLING.ADD_LABEL');
    await wrapper.setProps({
      chat: { ...wrapper.props('chat'), labels: ['regulado'] },
    });
    expect(wrapper.text()).not.toContain('HANDLING.ADD_LABEL');
    expect(chat.status).toBe('pending');
    expect(wrapper.emitted()).toEqual({});
  });

  it('keeps a transferred unassigned conversation visibly waiting for a person', () => {
    const wrapper = mount(BranefHandlingBadge, {
      props: {
        chat: { branef_resolution_enabled: true, status: 'open', meta: {} },
      },
    });
    expect(wrapper.get('[data-branef-handling="waiting"]').text()).toContain(
      'HANDLING.TRIAGE'
    );
  });

  it('adds no badge for another inbox or an already closed conversation', () => {
    const wrapper = mount(BranefHandlingBadge, {
      props: { chat: { status: 'pending' } },
    });
    expect(wrapper.find('[data-branef-handling]').exists()).toBe(false);
  });
});
