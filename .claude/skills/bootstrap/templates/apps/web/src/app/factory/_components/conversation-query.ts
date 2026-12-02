import { queryOptions } from "@tanstack/react-query";

import { everyMinute } from "@/app/_components/needs-me-query";
import type { Conversation } from "@/domain/factory";

/** The operator's panel reads the conversation with these, and `PrefetchedOperator` starts the same query on the server. */
export const conversationQuery = queryOptions({
  queryKey: ["factory", "conversation"],
  // Through a route handler (ARCHITECTURE.md).
  queryFn: async (): Promise<Conversation> => {
    const response = await fetch("/api/factory/conversation");
    if (!response.ok) throw new Error(`The factory's route answered ${response.status}`);
    return (await response.json()) as Conversation;
  },
  refetchInterval: (query) => everyMinute(query.state.data),
});
