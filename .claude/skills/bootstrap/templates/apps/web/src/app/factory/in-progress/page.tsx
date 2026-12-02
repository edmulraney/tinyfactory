import type { Metadata } from "next";
import { Suspense } from "react";

import { PrefetchedInProgress } from "./_components/prefetched-in-progress";

export const metadata: Metadata = { title: "In progress" };

export default function InProgressPage() {
  return (
    <div className="flex flex-1 flex-col font-sans">
      <Suspense fallback={<p className="mx-auto w-full max-w-3xl px-6 py-10 text-muted-foreground">Loading what is in progress</p>}>
        <PrefetchedInProgress />
      </Suspense>
    </div>
  );
}
