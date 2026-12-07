import { config } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import messages from '../../app/javascript/dashboard/i18n/locale/en/report.json';

config.global.plugins = [
  createI18n({ legacy: false, locale: 'en', messages: { en: messages } }),
];
