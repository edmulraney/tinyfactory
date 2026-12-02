import type { Metadata } from "next";
import { Suspense } from "react";

import { PrefetchedCostAndTime } from "./_components/prefetched-cost-and-time";

export const metadata: Metadata = { title: "Cost and time" };

export default function CostAndTimePage() {
  return (
    <div className="flex flex-1 flex-col font-sans">
      <Suspense fallback={<p className="mx-auto w-full max-w-3xl px-6 py-10 text-muted-foreground">Loading the cost and time</p>}>
        <PrefetchedCostAndTime />
      </Suspense>
    </div>
  );
}
