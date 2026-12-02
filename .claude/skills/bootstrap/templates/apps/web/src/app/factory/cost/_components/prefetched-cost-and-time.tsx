import { dehydrate, HydrationBoundary, noop } from "@tanstack/react-query";
import { connection } from "next/server";

import { FactoryRead } from "@/app/factory/_components/factory-read";
import { getCostAndTime } from "@/domain/factory";
import { getQueryClient } from "@/lib/query";

import { CostAndTime } from "./cost-and-time";
import { costQuery } from "./cost-query";

/** Starts reading today's cost and time on the server for each visit, and hands the read to `CostAndTime` in the browser while it runs. */
export async function PrefetchedCostAndTime() {
  await connection();
  const queryClient = getQueryClient();
  // Not awaited, as in PrefetchedNeedsMe.
  void queryClient.query({ ...costQuery, queryFn: getCostAndTime }).catch(noop);
  return (
    <HydrationBoundary state={dehydrate(queryClient)}>
      <FactoryRead page="Cost and time">
        <CostAndTime />
      </FactoryRead>
    </HydrationBoundary>
  );
}
