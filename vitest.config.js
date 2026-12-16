import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    exclude: ['e2e/**', 'ux-review/**', 'tests/static/**', 'vendor/**', 'node_modules/**'],
  },
});
