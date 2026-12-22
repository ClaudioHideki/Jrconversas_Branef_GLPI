import { computed } from 'vue';
import { useRoute } from 'vue-router';
import { useStore } from 'vuex';
import { useAccount } from 'dashboard/composables/useAccount';
import labels from '../../../../i18n/locale/en/jrcGlpi.json';

export const reportViews = [
  {
    key: 'overview',
    label: 'Desempenho da operação',
    icon: 'i-lucide-chart-column',
  },
  {
    key: 'tickets',
    label: 'Painel operacional BRANEF',
    icon: 'i-lucide-tickets',
  },
  { key: 'bot', label: labels.JRC_GLPI.botReport.title, icon: 'i-lucide-bot' },
];

export function useBranefReports() {
  const route = useRoute();
  const store = useStore();
  const { currentAccount, accountId } = useAccount();
  const isBranefAdmin = computed(
    () =>
      !!currentAccount.value?.branef_workspace &&
      store.getters.getCurrentRole === 'administrator'
  );
  const view = computed(() => {
    if (!isBranefAdmin.value) return null;
    if (route.name !== 'account_overview_reports') return 'overview';
    return (
      reportViews.find(item => item.key === route.query.view)?.key || 'overview'
    );
  });
  return { accountId, isBranefAdmin, view };
}
