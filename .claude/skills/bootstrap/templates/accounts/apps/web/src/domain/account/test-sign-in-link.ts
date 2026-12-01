import { createHash, randomBytes } from "node:crypto";

import { signInLinkReturnAddress } from "./neon-auth";
import { replaceSignInLinkToken } from "./repository";

/**
 * For the end-to-end tests, which have no inbox: a link that signs in as `email`, or `null` when no link was sent to
 * it. Neon Auth keeps only a hash of a link's token (SHA-256, in base64url), so the link it emailed cannot be read
 * back; this gives that link a token of its own. Never in production, and only for an address nobody owns, so that on
 * a preview, which holds a copy of production's accounts, it signs in no real person.
 */
export async function testSignInLink(email: string, origin: string): Promise<string | null> {
  const baseUrl = process.env.NEON_AUTH_BASE_URL;
  if (process.env.VERCEL_ENV === "production" || !email.endsWith("@example.com") || !baseUrl) return null;
  const token = randomBytes(32).toString("base64url");
  const storedToken = createHash("sha256").update(token).digest("base64url");
  if (!(await replaceSignInLinkToken(email, storedToken))) return null;
  const link = new URL(`${baseUrl}/magic-link/verify`);
  link.searchParams.set("token", token);
  link.searchParams.set("callbackURL", signInLinkReturnAddress(origin));
  return link.href;
}
