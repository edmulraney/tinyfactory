import type { Metadata } from "next";
import { Suspense } from "react";

import { PrefetchedItem } from "./_components/prefetched-item";

export const metadata: Metadata = { title: "Needs me" };

export default function ItemPage({ params }: PageProps<"/factory/[number]">) {
  return (
    <div className="flex flex-1 flex-col font-sans">
      <Suspense fallback={<p className="mx-auto w-full max-w-3xl px-6 py-10 text-muted-foreground">Loading the item</p>}>
        <PrefetchedItem params={params} />
      </Suspense>
    </div>
  );
}
