import { RATE_LIMITED, retryRateLimited } from "./sign-in-link";
import { expect, test } from "./test";

// Answers each attempt with the next of `answers`, throwing one that is an Error, and records each wait.
function steps(...answers: (string | typeof RATE_LIMITED | Error)[]) {
  const waits: number[] = [];
  const attempt = async () => {
    const answer = answers.shift();
    if (answer instanceof Error) throw answer;
    return answer ?? "no answer left";
  };
  return { attempt, wait: async (ms: number) => void waits.push(ms), waits };
}

test("tries a rate-limited sign-in again after 10 to 15 seconds", async () => {
  const { attempt, wait, waits } = steps(RATE_LIMITED, "signed in");
  expect(await retryRateLimited(attempt, wait)).toBe("signed in");
  expect(waits).toHaveLength(1);
  expect(waits[0]).toBeGreaterThanOrEqual(10_000);
  expect(waits[0]).toBeLessThanOrEqual(15_000);
});

test("fails at once, with no wait, on any other error", async () => {
  const { attempt, wait, waits } = steps(new Error("no sign-in link"), "signed in");
  await expect(retryRateLimited(attempt, wait)).rejects.toThrow("no sign-in link");
  expect(waits).toEqual([]);
});

test("fails when the sign-in is still rate limited after waits of 10, 20 and 40 seconds", async () => {
  const { attempt, wait, waits } = steps(RATE_LIMITED, RATE_LIMITED, RATE_LIMITED, RATE_LIMITED);
  await expect(retryRateLimited(attempt, wait)).rejects.toThrow("still rate limited");
  expect(waits).toHaveLength(3);
  [10_000, 20_000, 40_000].forEach((least, retry) => {
    expect(waits[retry]).toBeGreaterThanOrEqual(least);
    expect(waits[retry]).toBeLessThanOrEqual(least * 1.5);
  });
});
