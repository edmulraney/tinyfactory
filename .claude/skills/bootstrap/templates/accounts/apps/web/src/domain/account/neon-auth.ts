import { createNeonAuth } from "@neondatabase/auth/next/server";

export const SIGN_IN_PATH = "/sign-in";

// Created per call: a build and a local run import this module with neither variable set.
export function neonAuth() {
  const baseUrl = process.env.NEON_AUTH_BASE_URL;
  const secret = process.env.NEON_AUTH_COOKIE_SECRET;
  return baseUrl && secret ? createNeonAuth({ baseUrl, cookies: { secret } }) : null;
}
