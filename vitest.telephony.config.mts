import base from './vitest.config';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  ...base,
  test: {
    ...base.test,
    setupFiles: ['test/telephony_reports/vue_setup.js'],
    include: [
      'app/javascript/dashboard/routes/dashboard/settings/reports/telephony/*.spec.js',
    ],
  },
});
