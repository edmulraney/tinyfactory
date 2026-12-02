import { dehydrate, HydrationBoundary, noop } from "@tanstack/react-query";
import { connection } from "next/server";

import { needsMeQuery } from "@/app/_components/needs-me-query";
import { getNeedsMe } from "@/domain/factory";
import { getQueryClient } from "@/lib/query";

import { FactoryRead } from "./factory-read";
import { NeedsMe } from "./needs-me";

/** Starts reading what waits on the server for each visit, and hands the read to `NeedsMe` in the browser while it runs. */
export async function PrefetchedNeedsMe() {
  // The visitor's own cookie, read for each request.
  await connection();
  const queryClient = getQueryClient();
  // Not awaited: the page streams on, and the pending read is handed over. The server reads the
  // domain itself (ARCHITECTURE.md).
  void queryClient.query({ ...needsMeQuery, queryFn: getNeedsMe }).catch(noop);
  return (
    <HydrationBoundary state={dehydrate(queryClient)}>
      <FactoryRead page="Needs me">
        <NeedsMe />
      </FactoryRead>
    </HydrationBoundary>
  );
}
