import { type CSSProperties, useId } from "react";

import { usd } from "@/app/factory/_components/format";
import type { WeekUsage as Week } from "@/domain/factory";

type WeekUsageProps = { week: Week };

/** This week's spend, against the plan's weekly limit when a session recorded its share. */
export function WeekUsage({ week }: WeekUsageProps) {
  const heading = useId();
  const used = week.utilization === null ? null : Math.round(week.utilization * 100);
  const left = Math.max(0, 100 - (used ?? 0));
  return (
    <section aria-labelledby={heading} className="flex flex-col gap-3">
      <h2 id={heading} className="text-lg font-semibold tracking-tight">
        This week
      </h2>
      <div className="flex max-w-md flex-col gap-1.5 text-sm">
        {used !== null && (
          <>
            <div
              role="meter"
              aria-labelledby={heading}
              aria-valuemin={0}
              aria-valuemax={100}
              aria-valuenow={used}
              aria-valuetext={`${used}% of the plan's weekly limit used, ${left}% left`}
              className="relative h-2 overflow-hidden rounded-full bg-chart-1"
              style={{ "--used": `${Math.min(used, 100)}%` } as CSSProperties}
            >
              <div className="absolute inset-y-0 left-0 w-(--used) rounded-full bg-chart-5" />
            </div>
            <div className="flex justify-between gap-3 tabular-nums">
              <span>{used}% used</span>
              <span className="text-muted-foreground">{left}% left</span>
            </div>
          </>
        )}
        <p className="text-muted-foreground tabular-nums">{usd(week.spentUsd)} spent since Monday</p>
      </div>
    </section>
  );
}
