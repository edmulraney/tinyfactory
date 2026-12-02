import { queryOptions } from "@tanstack/react-query";

import { everyMinute } from "@/app/_components/needs-me-query";
import type { InProgress } from "@/domain/factory";

/** In progress reads with these, and `PrefetchedInProgress` starts the same query on the server. */
export const inProgressQuery = queryOptions({
  queryKey: ["factory", "in-progress"],
  // Through a route handler (ARCHITECTURE.md).
  queryFn: async (): Promise<InProgress> => {
    const response = await fetch("/api/factory/in-progress");
    if (!response.ok) throw new Error(`The factory's route answered ${response.status}`);
    return (await response.json()) as InProgress;
  },
  refetchInterval: (query) => everyMinute(query.state.data),
});
