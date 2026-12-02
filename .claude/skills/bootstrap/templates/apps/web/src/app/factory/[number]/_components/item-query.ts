import { queryOptions } from "@tanstack/react-query";

import { everyMinute } from "@/app/_components/needs-me-query";
import type { ItemAnswer } from "@/domain/factory";

/** An item's detail reads it with these, and `PrefetchedItem` starts the same query on the server. */
export const itemQuery = (number: number) =>
  queryOptions({
    queryKey: ["factory", "items", number],
    // Through a route handler (ARCHITECTURE.md).
    queryFn: async (): Promise<ItemAnswer> => {
      const response = await fetch(`/api/factory/items/${number}`);
      if (!response.ok) throw new Error(`The factory's route answered ${response.status}`);
      return (await response.json()) as ItemAnswer;
    },
    refetchInterval: (query) => everyMinute(query.state.data),
  });
