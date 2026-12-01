import type { SQL } from "drizzle-orm";
import { PgDialect } from "drizzle-orm/pg-core";
import { expect, it, vi } from "vitest";

import { replaceSignInLinkToken } from "./repository";

const execute = vi.hoisted(() => vi.fn());
vi.mock("@/db/client", () => ({ db: () => ({ execute }) }));

it("looks for the link of exactly the address given, so `%` and `_` in it match only themselves", async () => {
  execute.mockResolvedValue({ rows: [] });
  expect(await replaceSignInLinkToken("%@example.com", "stored")).toBe(false);

  const asked = new PgDialect().sqlToQuery(execute.mock.calls[0][0] as SQL);
  const [, where] = asked.sql.split(" where ");
  expect(where).toContain("value::jsonb->>'email' end = $2");
  expect(where).not.toMatch(/like \$/);
  expect(asked.params).toEqual(["magic-link:stored", "%@example.com"]);
});

it("answers whether Neon Auth held a link for the address", async () => {
  execute.mockResolvedValue({ rows: [{ id: "v1" }] });
  expect(await replaceSignInLinkToken("visitor-1@example.com", "stored")).toBe(true);
});
