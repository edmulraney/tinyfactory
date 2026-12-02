// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { render, screen, within } from "@testing-library/react";
import { Suspense } from "react";
import { expect, test } from "vitest";

import type { Conversation } from "@/domain/factory";

import { conversationQuery } from "./conversation-query";
import { OperatorPanel } from "./operator-panel";

function renderWith(answer: Conversation) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  queryClient.setQueryData(conversationQuery.queryKey, answer);
  return render(
    <QueryClientProvider client={queryClient}>
      <Suspense fallback="Loading">
        <OperatorPanel />
      </Suspense>
    </QueryClientProvider>,
  );
}

test("with no ANTHROPIC_API_KEY on production, or for a visitor the console does not serve, there is no panel and no button", () => {
  for (const status of ["not found", "signed out"] as const) {
    const { container, unmount } = renderWith({ status });
    expect(container.textContent).toBe("");
    unmount();
  }
});

test("the panel shows the conversation: the owner's messages, and each answer with what the operator did and why it stopped short", () => {
  renderWith({
    status: "ok",
    number: 40,
    url: "https://github.com/o/r/issues/40",
    messages: [
      { from: "owner", text: "File it.", actions: [], error: null },
      { from: "operator", text: "Filed [#12](https://github.com/o/r/issues/12).", actions: ["Filed #12: Export as PDF"], error: "The Claude API's rate limit is reached." },
    ],
  });

  const panel = screen.getByRole("complementary", { name: "Operator" });
  const [owner, operator] = within(within(panel).getByRole("list", { name: "Conversation" })).getAllByRole("listitem");
  expect(owner.textContent).toBe("YouFile it.");
  expect(within(operator).getByRole("link", { name: "#12" }).getAttribute("href")).toBe("https://github.com/o/r/issues/12");
  expect(within(operator).getByRole("list", { name: "What the operator did" }).textContent).toBe("Filed #12: Export as PDF");
  expect(operator.textContent).toContain("The Claude API's rate limit is reached.");
  expect(within(panel).getByRole("link", { name: "Open on GitHub" }).getAttribute("href")).toBe("https://github.com/o/r/issues/40");
  expect(screen.getByRole("button", { name: "Ask the operator" })).toBeTruthy();
});

test("no element of HTML a reply holds reaches the page", () => {
  renderWith({ status: "ok", number: 40, url: "u", messages: [{ from: "operator", text: '<img src="x" onerror="alert(1)"><script>alert(2)</script>', actions: [], error: null }] });

  const panel = screen.getByRole("complementary", { name: "Operator" });
  expect(panel.querySelector("img, script")).toBeNull();
});
