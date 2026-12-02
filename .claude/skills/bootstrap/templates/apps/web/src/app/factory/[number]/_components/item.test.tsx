// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, render, screen } from "@testing-library/react";
import { Suspense } from "react";
import { expect, test, vi } from "vitest";

import type { ItemAnswer, ItemKind } from "@/domain/factory";

import { Item } from "./item";
import { itemQuery } from "./item-query";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn() }) }));

function renderItem(kind: ItemKind) {
  const answer: ItemAnswer = {
    status: "ok",
    item: { kind, number: 7, title: "Let a person share a report by link", summary: ["Share a report by a link.", "In two slices."], url: "https://github.com/o/r/issues/7", actions: [], product: null },
    waiting: 1,
  };
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  queryClient.setQueryData(itemQuery(7).queryKey, answer);
  render(
    <QueryClientProvider client={queryClient}>
      <Suspense>
        <Item number={7} />
      </Suspense>
    </QueryClientProvider>,
  );
}

test("an idea, a flagged ticket or a retro proposal shows its summary and a link to it on GitHub", () => {
  for (const kind of ["idea", "flagged ticket", "retro proposal"] as const) {
    renderItem(kind);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Let a person share a report by link");
    expect(screen.getByRole("region", { name: "Summary" }).textContent).toBe("SummaryShare a report by a link.In two slices.");
    expect(screen.getByRole("link", { name: "Open on GitHub" }).getAttribute("href")).toBe("https://github.com/o/r/issues/7");
    expect(screen.queryByRole("link", { name: "Preview" })).toBeNull();
    expect(screen.queryByRole("region", { name: /^Acceptance tests/ })).toBeNull();
    cleanup();
  }
});
