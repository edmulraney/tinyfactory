import { outboundCall } from "@/lib/outbound";

import { neonAuth, signInLinkReturnAddress } from "./neon-auth";
import type { SendSignInLinkResult } from "./types";

export async function sendSignInLink(email: string, origin: string): Promise<SendSignInLinkResult> {
  try {
    const auth = neonAuth();
    if (!auth) {
      console.error("Neon Auth did not send a sign-in link: NEON_AUTH_BASE_URL or NEON_AUTH_COOKIE_SECRET is not set");
      return "unreachable";
    }
    const { error } = await outboundCall("Neon Auth", auth.signIn.magicLink({ email, callbackURL: signInLinkReturnAddress(origin) }));
    if (!error) return "sent";
    if (error.code === "email_address_invalid") return "email refused";
    console.error("Neon Auth did not send a sign-in link", error);
  } catch (cause) {
    console.error("Neon Auth did not send a sign-in link", cause);
  }
  return "unreachable";
}
