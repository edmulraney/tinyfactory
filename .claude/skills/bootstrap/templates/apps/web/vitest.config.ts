import { fileURLToPath } from "node:url";
import { defineConfig } from "vitest/config";

export default defineConfig({
  resolve: { alias: { "@": fileURLToPath(new URL("./src", import.meta.url)) } },
  // globals: React Testing Library unmounts each test's components only when it finds a global afterEach.
  test: { include: ["src/**/*.test.{ts,tsx}"], passWithNoTests: true, globals: true },
});
