import type { Metadata } from "next";
import { Suspense } from "react";

import { PrefetchedNeedsMe } from "./_components/prefetched-needs-me";

export const metadata: Metadata = { title: "Needs me" };

export default function NeedsMePage() {
  return (
    <div className="flex flex-1 flex-col font-sans">
      <Suspense fallback={<p className="mx-auto w-full max-w-3xl px-6 py-10 text-muted-foreground">Loading what needs you</p>}>
        <PrefetchedNeedsMe />
      </Suspense>
    </div>
  );
}
