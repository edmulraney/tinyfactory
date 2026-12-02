import { Suspense } from "react";

import { PrefetchedOperator } from "./_components/prefetched-operator";

/** Every factory page, with the operator's panel beside it. The panel stays as the owner moves between pages. */
export default function FactoryLayout({ children }: LayoutProps<"/factory">) {
  return (
    <div className="flex flex-1">
      <div className="flex min-w-0 flex-1 flex-col">{children}</div>
      {/* No fallback: the panel appears once the conversation is read, beside a page that shows its own loading. */}
      <Suspense>
        <PrefetchedOperator />
      </Suspense>
    </div>
  );
}
