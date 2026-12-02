import { queryOptions } from "@tanstack/react-query";

import { everyMinute } from "@/app/_components/needs-me-query";
import type { CostAndTime } from "@/domain/factory";

/** Cost and time reads with these, and `PrefetchedCostAndTime` starts the same query on the server. */
export const costQuery = queryOptions({
  queryKey: ["factory", "cost"],
  // Through a route handler (ARCHITECTURE.md).
  queryFn: async (): Promise<CostAndTime> => {
    const response = await fetch("/api/factory/cost");
    if (!response.ok) throw new Error(`The factory's route answered ${response.status}`);
    return (await response.json()) as CostAndTime;
  },
  refetchInterval: (query) => everyMinute(query.state.data),
});
