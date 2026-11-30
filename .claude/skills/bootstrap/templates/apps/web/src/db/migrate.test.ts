import { afterEach, expect, it, vi } from "vitest";
import journal from "./migrations/meta/_journal.json";

// `execute` returns the migrations the database reports as applied.
const execute = vi.hoisted(() => vi.fn());
vi.mock("drizzle-orm/neon-http", () => ({ drizzle: () => ({ execute }) }));
vi.mock("drizzle-orm/neon-http/migrator", () => ({ migrate: async () => {} }));

const runScript = () => {
  vi.resetModules();
  vi.stubEnv("DATABASE_URL", "postgres://database.example/app");
  return import("./migrate.mjs");
};

afterEach(() => vi.unstubAllEnvs());

it("passes when the database has applied every migration in the journal", async () => {
  // Postgres returns a bigint as a string.
  execute.mockResolvedValue({ rows: journal.entries.map((entry) => ({ created_at: String(entry.when) })) });
  await expect(runScript()).resolves.toBeDefined();
});

it("fails the build, naming the migration, when Drizzle skipped one older than the newest applied", async () => {
  const [skipped] = journal.entries;
  execute.mockResolvedValue({ rows: [{ created_at: String(skipped.when + 1) }] });
  await expect(runScript()).rejects.toThrow(skipped.tag);
});
