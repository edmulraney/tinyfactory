import { defineConfig } from "drizzle-kit";

// Only `pnpm db:generate` reads this, and it connects to nothing. `src/db/migrate.mts` runs the
// migrations (ARCHITECTURE.md, "Database").
export default defineConfig({ dialect: "postgresql", schema: "./src/db/schema.ts", out: "./src/db/migrations" });
