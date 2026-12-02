import { randomBytes } from "node:crypto";

import { cookies } from "next/headers";

import { decrypt, deriveKey, encrypt } from "@/lib/cipher";

const SESSION_COOKIE = "factory-console";
const STATE_COOKIE = "factory-console-state";
// Long enough to sign in on GitHub, and short enough that a state left behind soon goes.
const STATE_MAX_AGE_S = 600;

const cookie = { httpOnly: true, secure: true, sameSite: "lax", path: "/" } as const;

// Production holds a secret of its own (.tinyfactory/decisions.md S935d). Elsewhere only the stand-in GitHub can
// sign in, since no client secret is set there, so the cookie holds nothing a known key exposes
// (.tinyfactory/decisions.md S935f).
function cookieKey(): Buffer | null {
  const secret = process.env.CONSOLE_COOKIE_SECRET ?? (process.env.VERCEL_ENV === "production" ? null : "stand-in");
  return secret ? deriveKey(secret, "factory console: the owner's GitHub token") : null;
}

/** A state to send GitHub with a sign-in, kept in the browser to compare with the one GitHub returns. */
export async function newSignInState(): Promise<string> {
  const state = randomBytes(16).toString("base64url");
  (await cookies()).set(STATE_COOKIE, state, { ...cookie, maxAge: STATE_MAX_AGE_S });
  return state;
}

/** Whether `state` is the one this browser's sign-in sent. A state is used once. */
export async function isSignInState(state: string | null): Promise<boolean> {
  const jar = await cookies();
  const sent = jar.get(STATE_COOKIE)?.value;
  jar.delete(STATE_COOKIE);
  return Boolean(sent && state && sent === state);
}

/** Keeps the owner's token, encrypted, for as long as GitHub said it lasts. */
export async function keepToken(token: string, expiresInS: number | undefined): Promise<boolean> {
  const key = cookieKey();
  if (!key) return false;
  (await cookies()).set(SESSION_COOKIE, encrypt(token, key), { ...cookie, maxAge: expiresInS });
  return true;
}

/** The owner's token, or `null` when the browser holds none this deployment can read. */
export async function readToken(): Promise<string | null> {
  const kept = (await cookies()).get(SESSION_COOKIE)?.value;
  const key = cookieKey();
  if (!kept || !key) return null;
  // Sealed under another key, or changed: as good as no cookie, and the page offers sign-in.
  return decrypt(kept, key);
}
