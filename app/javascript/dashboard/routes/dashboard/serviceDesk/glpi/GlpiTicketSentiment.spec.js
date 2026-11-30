import { describe, expect, it, vi } from 'vitest';
import { flushPromises, mount } from '@vue/test-utils';
import { reactive } from 'vue';
import { createI18n } from 'vue-i18n';
import Component from './GlpiTicketSentiment.vue';
import messages from 'dashboard/i18n/locale/en/jrcGlpi.json';

const setup = (allowed = true, wholeTicket = false) => {
  const state = reactive({ loading: {}, errors: {}, data: {} });
  const glpi = {
    state,
    session: {
      state: reactive({
        context: {
          available: true,
          capabilities: { reports: { index: allowed } },
        },
      }),
    },
    API: {
      analyzeSentiment: vi.fn(async () => ({
        analysis: { ticket_id: 101, status: 'no_public_text' },
      })),
    },
    run: vi.fn(async (key, action) => {
      state.data[key] = await action('3', new AbortController().signal);
    }),
    discard: vi.fn(key => {
      delete state.data[key];
    }),
  };
  const wrapper = mount(Component, {
    attachTo: document.body,
    props: { glpi, ticketId: 101, wholeTicket },
    global: {
      plugins: [
        createI18n({ legacy: false, locale: 'en', messages: { en: messages } }),
      ],
      stubs: {
        Button: {
          props: ['label', 'disabled'],
          template: '<button :disabled="disabled">{{ label }}</button>',
        },
      },
    },
  });
  return { wrapper, glpi, state };
};
const chooseOctober = async wrapper => {
  const fields = wrapper.findAll('input[type="date"]');
  await fields[0].setValue('2026-10-01');
  await fields[1].setValue('2026-10-31');
};
describe('GLPI ticket text sentiment in the existing Service Desk', () => {
  it('analyzes the selected ticket without asking for dates again', async () => {
    const { wrapper, glpi } = setup(true, true);
    expect(wrapper.find('input[type="date"]').exists()).toBe(false);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(glpi.API.analyzeSentiment).toHaveBeenCalledWith(
      '3',
      '101',
      { scope: 'ticket' },
      expect.any(AbortSignal)
    );
    expect(wrapper.emitted('completed')[0][0].ticket_id).toBe(101);
    wrapper.unmount();
  });
  it('does not offer analysis without the native reporting capability', () => {
    const { wrapper, glpi } = setup(false);
    expect(wrapper.find('form').exists()).toBe(false);
    expect(glpi.run).not.toHaveBeenCalled();
    wrapper.unmount();
  });
  it('submits the actual ticket and inclusive date selection once, without presenting empty text as a sentiment', async () => {
    const { wrapper, glpi } = setup();
    await chooseOctober(wrapper);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(glpi.API.analyzeSentiment).toHaveBeenCalledWith(
      '3',
      '101',
      { from: '2026-10-01', to: '2026-11-01' },
      expect.any(AbortSignal)
    );
    expect(wrapper.text()).toContain(messages.JRC_GLPI.sentiment.no_text);
    expect(wrapper.find('[data-testid="glpi-sentiment-result"]').exists()).toBe(
      false
    );
    await wrapper.get('form').trigger('submit');
    expect(glpi.API.analyzeSentiment).toHaveBeenCalledTimes(1);
    wrapper.unmount();
  });
  it('clears previous results on period or ticket changes and does not render a late response from a previous ticket', async () => {
    const { wrapper, state, glpi } = setup();
    await chooseOctober(wrapper);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    await wrapper.findAll('input')[1].setValue('2026-11-30');
    expect(wrapper.text()).not.toContain(messages.JRC_GLPI.sentiment.no_text);
    await wrapper.setProps({ ticketId: 202 });
    state.data['sentiment:101'] = {
      analysis: { ticket_id: 101, status: 'no_public_text' },
    };
    await flushPromises();
    expect(wrapper.text()).not.toContain(messages.JRC_GLPI.sentiment.no_text);
    expect(wrapper.findAll('input')[0].element.value).toBe('');
    expect(glpi.discard).toHaveBeenCalledWith('sentiment:101');
    wrapper.unmount();
  });
  it('shows the authorized public transcript in a saved detail and leaves the selection download in the parent dialog', async () => {
    const { wrapper } = setup();
    await wrapper.setProps({
      readOnly: true,
      savedAnalysis: {
        ticket_id: 101,
        status: 'analyzed',
        ticket_metadata: {
          date: '2026-10-02 09:00:00',
          technician: 'Técnico atribuído de exemplo',
          time_to_resolve: '2026-10-04 18:00:00',
          solvedate: '2026-10-03 12:00:00',
        },
        assignment: { technician_ids: [23], group_ids: [] },
        period: { timezone: 'America/Sao_Paulo' },
        report: {
          customer_sentiment: 'neutral',
          agent_sentiment: 'neutral',
          risks: [],
          recommendations: [],
          evidence: [],
        },
        conversation: [
          {
            id: 'Ticket/101',
            author_id: 14,
            role: 'customer',
            occurred_at: '2026-10-02T12:00:00Z',
            content: 'Mensagem pública <i>literal</i>',
          },
          {
            id: 'ITILFollowup/27',
            author_id: 23,
            author_name: 'Técnica de exemplo',
            role: 'operator',
            occurred_at: '2026-10-03T12:00:00Z',
            content: 'Resposta curta',
            truncated: true,
          },
        ],
      },
    });
    expect(wrapper.text()).toContain('Prazo de solução');
    expect(wrapper.text()).toContain('04/10/2026');
    await wrapper
      .findAll('nav button')
      .find(item => item.text() === 'Registros do chamado')
      .trigger('click');
    const timeline = wrapper.get('[data-testid="glpi-analysis-conversation"]');
    expect(timeline.text()).toContain('Mensagem pública <i>literal</i>');
    expect(timeline.find('i').exists()).toBe(false);
    expect(timeline.text()).toContain('Autor GLPI #23');
    expect(timeline.text()).toContain('Técnica de exemplo');
    expect(wrapper.text()).toContain('Técnico atribuído de exemplo (23)');
    expect(timeline.text()).toContain('Trecho reduzido');
    expect(wrapper.text()).not.toContain(messages.JRC_GLPI.sentiment.download);
    wrapper.unmount();
  });
  it('shows unknown authorship without a score, provenance, a partial window and only the confirmed token receipt', async () => {
    const { wrapper, state, glpi } = setup();
    glpi.API.analyzeSentiment.mockResolvedValue({
      analysis: {
        ticket_id: 101,
        status: 'analyzed',
        model: 'account-model',
        period: {
          from: '2026-11-01T00:00:00-03:00',
          to_exclusive: '2026-11-23T17:00:00-03:00',
          timezone: 'America/Sao_Paulo',
          partial: true,
        },
        usage: { input_tokens: 12, output_tokens: 9, total_tokens: 21 },
        source_window: {
          analyzed_records: 2,
          omitted_records: 1,
          truncated_records: 1,
        },
        report: {
          summary: 'Amostra pública sintética',
          customer_sentiment: 'insufficient_data',
          agent_sentiment: 'insufficient_data',
          quality_score: null,
          risks: [],
          recommendations: [],
          evidence: [
            { message_id: 'ITILFollowup/22', observation: 'Texto da amostra' },
          ],
          limitations: 'Autoria não comprovada',
        },
      },
    });
    await chooseOctober(wrapper);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(wrapper.text()).toContain(messages.JRC_GLPI.sentiment.partial);
    expect(wrapper.text()).toContain('ITILFollowup/22');
    expect(wrapper.text()).not.toContain('Entrada: 12; saída: 9; total: 21.');
    expect(wrapper.text()).toContain('Não foi possível avaliar');
    expect(wrapper.text()).not.toContain('estimado');
    const result = wrapper.get('[data-testid="glpi-sentiment-result"]');
    const sectionButton = label =>
      result.findAll('nav button').find(button => button.text() === label);
    const evidence = result
      .findAll('li')
      .find(item => item.text().includes('ITILFollowup/22'));
    expect(evidence.isVisible()).toBe(false);
    await sectionButton('Registros do chamado').trigger('click');
    expect(evidence.isVisible()).toBe(true);
    expect(
      sectionButton('Registros do chamado').attributes('aria-pressed')
    ).toBe('true');
    await sectionButton('Nota e critérios').trigger('click');
    expect(evidence.isVisible()).toBe(false);
    state.errors['sentiment:101'] = { code: 'provider_rate_limited' };
    delete state.data['sentiment:101'];
    await flushPromises();
    expect(wrapper.get('[role="alert"]').text()).toContain(
      'provider_rate_limited'
    );
    expect(wrapper.find('[data-testid="glpi-sentiment-result"]').exists()).toBe(
      false
    );
    wrapper.unmount();
  });
});
