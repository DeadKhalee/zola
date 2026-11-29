import { defineConfig } from 'vitest/config';
export default defineConfig({
  test: { setupFiles: ['test/setup.ts'], testTimeout: 30000, hookTimeout: 60000, fileParallelism: false, include: ['test/**/*.test.ts'] },
});
