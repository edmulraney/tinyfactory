// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { render, screen } from "@testing-library/react";
import { Suspense } from "react";
import { expect, test } from "vitest";

import { needsMeQuery } from "@/app/_components/needs-me-query";
import type { InProgress as InProgressAnswer, NeedsMe } from "@/domain/factory";

import { InProgress } from "./in-progress";
import { inProgressQuery } from "./in-progress-query";

const NOTHING_WAITS: NeedsMe = { status: "ok", items: [] };

function renderWith(answer: InProgressAnswer) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  queryClient.setQueryData(inProgressQuery.queryKey, answer);
  queryClient.setQueryData(needsMeQuery.queryKey, NOTHING_WAITS);
  return render(
    <QueryClientProvider client={queryClient}>
      <Suspense fallback="Loading">
        <InProgress />
      </Suspense>
    </QueryClientProvider>,
  );
}

test("with no ticket in progress, In progress shows 0 of 5 slots in use and says nothing is in progress", () => {
  renderWith({ status: "ok", limit: 5, tickets: [] });

  expect(screen.getByText("0 of 5 slots in use")).toBeTruthy();
  expect(screen.getByText("Nothing is in progress.")).toBeTruthy();
  expect(screen.queryAllByRole("article")).toHaveLength(0);
});
