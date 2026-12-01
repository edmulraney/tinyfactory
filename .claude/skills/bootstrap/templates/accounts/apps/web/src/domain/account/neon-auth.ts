import { createNeonAuth } from "@neondatabase/auth/next/server";

export const SIGN_IN_PATH = "/sign-in";

// Where Neon Auth sends whoever opens a sign-in link: `src/app/sign-in/link/route.ts`. In full, because Neon Auth
// resolves a bare path against its own address.
export const signInLinkReturnAddress = (origin: string) => `${origin}${SIGN_IN_PATH}/link`;

// Created per call: a build and a local run import this module with neither variable set.
export function neonAuth() {
  const baseUrl = process.env.NEON_AUTH_BASE_URL;
  const secret = process.env.NEON_AUTH_COOKIE_SECRET;
  return baseUrl && secret ? createNeonAuth({ baseUrl, cookies: { secret } }) : null;
}
