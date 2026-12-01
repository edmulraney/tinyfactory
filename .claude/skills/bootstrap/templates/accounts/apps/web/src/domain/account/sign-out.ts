import { outboundCall } from "@/lib/outbound";

import { neonAuth } from "./neon-auth";

/** Throws when Neon Auth does not sign out, because the visitor is signed out only once its cookies are gone. */
export async function signOut(): Promise<void> {
  const auth = neonAuth();
  if (!auth) return;
  const { error } = await outboundCall("Neon Auth", auth.signOut());
  if (error) throw new Error(`Neon Auth did not sign out: ${error.message ?? error.status}`);
}
