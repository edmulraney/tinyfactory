import { outboundCall } from "@/lib/outbound";

import { neonAuth } from "./neon-auth";

// Neon Auth adds this one-use code to the return address of a link it accepts, and none to a used or expired one.
const ONE_USE_CODE = "neon_auth_session_verifier";

/** Signs in whoever a sign-in link returned to `returned`, and answers whether it did. Call it where a cookie can be set: a route handler, not a page. */
export async function finishSignInLink(returned: URL): Promise<boolean> {
  const code = returned.searchParams.get(ONE_USE_CODE);
  const auth = neonAuth();
  if (!code || !auth) return false;
  try {
    // Neon Auth's middleware trades the code only beside a cookie that a sign-in by link never leaves, and asking for
    // the session with the code makes the same trade. The SDK sends any query it is given, though its types name two.
    const query: Record<string, string> = { [ONE_USE_CODE]: code };
    const { data, error } = await outboundCall("Neon Auth", auth.getSession({ query }));
    if (data?.session) return true;
    console.error("Neon Auth did not trade a sign-in link's code for a session", error ?? "it answered with no session");
  } catch (cause) {
    console.error("Neon Auth did not trade a sign-in link's code for a session", cause);
  }
  return false;
}
