// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { render, screen } from "@testing-library/react";
import { Suspense } from "react";
import { expect, test } from "vitest";

import { needsMeQuery } from "@/app/_components/needs-me-query";
import type { CostAndTime as CostAndTimeAnswer, NeedsMe } from "@/domain/factory";

import { CostAndTime } from "./cost-and-time";
import { costQuery } from "./cost-query";

const NOTHING_WAITS: NeedsMe = { status: "ok", items: [] };

function renderWith(answer: CostAndTimeAnswer) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  queryClient.setQueryData(costQuery.queryKey, answer);
  queryClient.setQueryData(needsMeQuery.queryKey, NOTHING_WAITS);
  return render(
    <QueryClientProvider client={queryClient}>
      <Suspense fallback="Loading">
        <CostAndTime />
      </Suspense>
    </QueryClientProvider>,
  );
}

test("with no ticket merged today, Cost and time shows the week's usage bar and says nothing merged today", () => {
  renderWith({ status: "ok", spentUsd: 0, merged: [], agents: [], week: { spentUsd: 3.2, utilization: 0.08 } });

  expect(screen.getByRole("meter", { name: "This week" }).getAttribute("aria-valuenow")).toBe("8");
  expect(screen.getByText("$3.20 spent since Monday")).toBeTruthy();
  expect(screen.getByText("Nothing merged today.")).toBeTruthy();
  expect(screen.queryByRole("table", { name: /^Merged today/ })).toBeNull();
});

test("with no session recording the plan's weekly limit, the week shows its spend alone", () => {
  renderWith({ status: "ok", spentUsd: 0, merged: [], agents: [], week: { spentUsd: 3.2, utilization: null } });

  expect(screen.queryByRole("meter")).toBeNull();
  expect(screen.getByText("$3.20 spent since Monday")).toBeTruthy();
});
