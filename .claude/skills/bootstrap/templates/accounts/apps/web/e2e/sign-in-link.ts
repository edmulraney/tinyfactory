import { randomUUID } from "node:crypto";
import type { Locator, Page } from "@playwright/test";

import { expect, test } from "./test";

// A deployment (BASE_URL, as CI sets it to the preview) has Neon Auth on its own database branch, so the accounts made
// here never reach production. A local run has none unless NEON_AUTH_BASE_URL is set, and there the form can only say
// that the sign-in service cannot be reached.
export const hasNeonAuth = Boolean(process.env.BASE_URL ?? process.env.NEON_AUTH_BASE_URL);

export const UNREACHABLE = "The sign-in service cannot be reached. Try again in a minute.";
const LINK_PROBLEM = "That sign-in link no longer works. Ask for a new one.";
// Neon Auth's own page, where it answers a link it rate limits.
const TOO_MANY_REQUESTS = "Too many requests. Please try again later.";

/** An address nobody owns: a test's sign-in link comes from the deployment, never from an inbox. */
export function newEmail() {
  return `visitor-${randomUUID()}@example.com`;
}

export const RATE_LIMITED = Symbol("rate limited");
const RETRY_WAITS_MS = [10_000, 20_000, 40_000];

/**
 * Neon Auth rate limits sign-in, and tests running side by side meet the limit. While `attempt` answers RATE_LIMITED
 * it runs again after 10, 20 and 40 seconds, each with up to half again as jitter so that workers limited together
 * ask again apart. Anything it throws fails at once.
 */
export async function retryRateLimited<T>(attempt: () => Promise<T | typeof RATE_LIMITED>, wait: (ms: number) => Promise<void>): Promise<T> {
  for (const backoff of RETRY_WAITS_MS) {
    const result = await attempt();
    if (result !== RATE_LIMITED) return result;
    await wait(backoff * (1 + Math.random() / 2));
  }
  const result = await attempt();
  if (result === RATE_LIMITED) throw new Error(`Neon Auth still rate limited the sign-in after ${RETRY_WAITS_MS.length} retries`);
  return result;
}

/** Asks for a sign-in link on a fresh sign-in page, and waits for the form's answer. */
export async function askForSignInLink(page: Page, email: string) {
  await page.goto("/sign-in");
  await page.getByLabel("Email address").fill(email);
  await page.getByRole("button", { name: "Email me a sign-in link", exact: true }).click();
  const main = page.getByRole("main");
  await settle(main.getByRole("status").or(main.getByRole("alert")));
}

/** Signs in as `email` by a fresh link, on a deployment with Neon Auth. */
export async function signInByLink(page: Page, email: string) {
  const main = page.getByRole("main");
  await retryRateLimited(
    async () => {
      await askForSignInLink(page, email);
      if (await main.getByRole("alert").filter({ hasText: UNREACHABLE }).isVisible()) return RATE_LIMITED;
      await expect(main.getByRole("status")).toContainText("Check your email");

      const response = await page.request.post(`/api/test/sign-in-link?email=${encodeURIComponent(email)}`);
      expect(response.ok(), `no sign-in link for ${email}`).toBe(true);
      await page.goto((await response.json()).link);
      const signedIn = main.getByText(email, { exact: true });
      const limited = main.getByRole("alert").filter({ hasText: LINK_PROBLEM }).or(page.getByText(TOO_MANY_REQUESTS));
      await settle(signedIn.or(limited));
      return (await signedIn.isVisible()) || RATE_LIMITED;
    },
    (ms) => waitOut(page, ms),
  );
}

// A busy preview can take longer than an assertion's 5 seconds, and the time waited must not use up the test's own.
async function settle(answer: Locator) {
  const started = Date.now();
  await expect(answer.first()).toBeVisible({ timeout: 30_000 });
  test.info().setTimeout(test.info().timeout + (Date.now() - started));
}

async function waitOut(page: Page, ms: number) {
  test.info().setTimeout(test.info().timeout + ms);
  await page.waitForTimeout(ms);
}
