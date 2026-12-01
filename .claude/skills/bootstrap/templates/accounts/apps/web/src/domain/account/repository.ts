import { sql } from "drizzle-orm";

import { db } from "@/db/client";

/**
 * Makes the sign-in link Neon Auth holds for `email` open with a token whose stored form is `storedToken`, and answers
 * whether it holds one. Neon Auth keeps its tables in this database, in the schema `neon_auth`, and stores a link as a
 * row whose `identifier` is `magic-link:` and the token's stored form, and whose `value` is JSON naming the address.
 */
export async function replaceSignInLinkToken(email: string, storedToken: string): Promise<boolean> {
  // `case` and not `and`: Postgres may test the two halves of an `and` in either order, and the table's other rows
  // need not hold JSON, which the cast fails on.
  const { rows } = await db().execute(
    sql`update neon_auth.verification set identifier = ${`magic-link:${storedToken}`} where case when identifier like 'magic-link:%' then value::jsonb->>'email' end = ${email} returning id`,
  );
  return rows.length > 0;
}
