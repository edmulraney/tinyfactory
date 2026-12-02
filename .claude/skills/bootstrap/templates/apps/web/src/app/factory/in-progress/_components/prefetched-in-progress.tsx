import { dehydrate, HydrationBoundary, noop } from "@tanstack/react-query";
import { connection } from "next/server";

import { FactoryRead } from "@/app/factory/_components/factory-read";
import { getInProgress } from "@/domain/factory";
import { getQueryClient } from "@/lib/query";

import { InProgress } from "./in-progress";
import { inProgressQuery } from "./in-progress-query";

/** Starts reading what is in progress on the server for each visit, and hands the read to `InProgress` in the browser while it runs. */
export async function PrefetchedInProgress() {
  await connection();
  const queryClient = getQueryClient();
  // Not awaited, as in PrefetchedNeedsMe.
  void queryClient.query({ ...inProgressQuery, queryFn: getInProgress }).catch(noop);
  return (
    <HydrationBoundary state={dehydrate(queryClient)}>
      <FactoryRead page="In progress">
        <InProgress />
      </FactoryRead>
    </HydrationBoundary>
  );
}
