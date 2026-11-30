import { connection } from "next/server";

import { outboundCall } from "@/lib/outbound";

import { neonAuth } from "./neon-auth";
import type { Account } from "./types";

export async function getAccount(): Promise<Account | null> {
  // First: a build has no request, Neon Auth fails without one, and Next.js would cache "signed out" for every visitor.
  await connection();
  try {
    const auth = neonAuth();
    if (!auth) return null;
    const { data, error } = await outboundCall("Neon Auth", auth.getSession());
    if (error) console.error("Neon Auth could not read the session", error);
    return data?.user ? { id: data.user.id, email: data.user.email } : null;
  } catch (cause) {
    console.error("Neon Auth could not read the session", cause);
    return null;
  }
}
