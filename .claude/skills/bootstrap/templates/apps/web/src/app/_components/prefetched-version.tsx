import { dehydrate, HydrationBoundary, noop } from "@tanstack/react-query";
import { connection } from "next/server";

import { getHealth } from "@/domain/health";
import { getQueryClient } from "@/lib/query";

import { healthQuery } from "./health-query";
import { Version } from "./version";

export async function PrefetchedVersion() {
  await connection();
  const queryClient = getQueryClient();
  // Not awaited, so the page streams while the query is pending. On the server, the query calls
  // the domain directly (decisions S688b).
  void queryClient.query({ ...healthQuery, queryFn: getHealth }).catch(noop);
  return (
    <HydrationBoundary state={dehydrate(queryClient)}>
      <Version />
    </HydrationBoundary>
  );
}
