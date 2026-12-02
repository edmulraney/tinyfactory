import { queryOptions } from "@tanstack/react-query";

import type { NeedsMe } from "@/domain/factory";

const MINUTE_MS = 60_000;

/**
 * A factory page reads GitHub again each minute while it is visible. An answer that only the
 * visitor's own step changes, signing in or in as another account, is not read again.
 */
export const everyMinute = (answer: { status: string } | undefined) => (answer?.status === "signed out" || answer?.status === "not found" ? false : MINUTE_MS);

/** The factory badge and Needs me read what waits with these, and `PrefetchedNeedsMe` starts the same query on the server. */
export const needsMeQuery = queryOptions({
  queryKey: ["factory", "needs-me"],
  // Through a route handler (ARCHITECTURE.md).
  queryFn: async (): Promise<NeedsMe> => {
    const response = await fetch("/api/factory/needs-me");
    if (!response.ok) throw new Error(`The factory's route answered ${response.status}`);
    return (await response.json()) as NeedsMe;
  },
  refetchInterval: (query) => everyMinute(query.state.data),
});
