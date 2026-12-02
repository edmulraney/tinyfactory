import { dehydrate, HydrationBoundary, noop } from "@tanstack/react-query";
import { connection } from "next/server";

import { getConversation } from "@/domain/factory";
import { getQueryClient } from "@/lib/query";

import { conversationQuery } from "./conversation-query";
import { OperatorPanel } from "./operator-panel";
import { OperatorRead } from "./operator-read";

/** Starts reading the conversation on the server, and hands the read to `OperatorPanel` in the browser while it runs. */
export async function PrefetchedOperator() {
  await connection();
  const queryClient = getQueryClient();
  // Not awaited, as in PrefetchedNeedsMe.
  void queryClient.query({ ...conversationQuery, queryFn: getConversation }).catch(noop);
  return (
    <HydrationBoundary state={dehydrate(queryClient)}>
      <OperatorRead>
        <OperatorPanel />
      </OperatorRead>
    </HydrationBoundary>
  );
}
