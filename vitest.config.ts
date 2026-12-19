import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    include: ['tests/**/*.test.ts'],
    globalSetup: ['tests/global-setup.ts'],
    fileParallelism: false,
    testTimeout: 30000,
    hookTimeout: 120000,
    pool: 'forks',
    env: {
      NODE_ENV: 'test',
      DATABASE_URL: 'postgres://choice:choice@127.0.0.1:55433/choice_test',
      WHATSAPP_ACCESS_TOKEN: '',
      COOKIE_SECURE: 'false',
    },
  },
});
