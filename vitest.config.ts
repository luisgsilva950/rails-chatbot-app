import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    environment: "jsdom",
    setupFiles: ["test/javascript/setup.ts"],
    include: ["test/javascript/**/*.test.{ts,tsx}"],
    restoreMocks: true,
    clearMocks: true,
  },
});
