// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { act, cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, test, vi } from "vitest";

import type { NeedsMe } from "@/domain/factory";

import { FactoryBadge } from "./factory-badge";
import { needsMeQuery } from "./needs-me-query";

const path = vi.hoisted(() => ({ current: "/" }));
vi.mock("next/navigation", () => ({ usePathname: () => path.current }));

function renderBadge(answer: NeedsMe) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  queryClient.setQueryData(needsMeQuery.queryKey, answer);
  render(
    <QueryClientProvider client={queryClient}>
      <FactoryBadge />
    </QueryClientProvider>,
  );
}

const waiting = (count: number): NeedsMe => ({
  status: "ok",
  items: Array.from({ length: count }, (_, i) => ({ kind: "idea", number: i + 1, title: `Idea ${i + 1}`, summary: [], url: `https://github.com/o/r/issues/${i + 1}`, actions: [] })),
});

const pressShortcut = (modifier = "Control") => userEvent.keyboard(`{${modifier}>}.{/${modifier}}`);

afterEach(() => {
  path.current = "/";
  localStorage.clear();
  vi.restoreAllMocks();
});

test("signed out of the console, a page shows no badge", () => {
  renderBadge({ status: "signed out" });
  expect(document.body.textContent).toBe("");
});

test("shows no badge to an account that is not the owner", () => {
  renderBadge({ status: "not found" });
  expect(document.body.textContent).toBe("");
});

test("signed in to the console as the owner and never having pressed the keys, a page shows the badge with the count of what waits", () => {
  renderBadge(waiting(1));
  const badge = screen.getByRole("link", { name: "Factory, 1 needs you" });
  expect(badge.textContent).toBe("TF1");
  expect(badge.getAttribute("href")).toBe("/factory");
});

test("is not on a factory page, where the subnav counts what waits", () => {
  path.current = "/factory/12";
  renderBadge(waiting(2));
  expect(document.body.textContent).toBe("");
});

test("a badge shown with the keys still shows when the product is opened again", async () => {
  renderBadge({ status: "signed out" });
  await pressShortcut();
  cleanup();

  renderBadge({ status: "signed out" });
  const badge = screen.getByRole("link", { name: "Factory" });
  expect(badge.textContent).toBe("TF");
  expect(badge.getAttribute("href")).toBe("/factory");
});

test("pressing the keys again hides the badge, and it stays hidden when the product is opened again", async () => {
  renderBadge({ status: "signed out" });
  await pressShortcut();
  expect(screen.getByRole("link", { name: "Factory" }).textContent).toBe("TF");
  await pressShortcut();
  expect(document.body.textContent).toBe("");
  cleanup();

  renderBadge({ status: "signed out" });
  expect(document.body.textContent).toBe("");
});

test("Cmd, the modifier on a Mac, shows the badge as Ctrl does", async () => {
  renderBadge({ status: "signed out" });
  await pressShortcut("Meta");
  expect(screen.getByRole("link", { name: "Factory" }).textContent).toBe("TF");
});

test("holding the keys down shows the badge and does not hide it again", async () => {
  renderBadge({ status: "signed out" });
  await pressShortcut();
  act(() => {
    window.dispatchEvent(new KeyboardEvent("keydown", { key: ".", ctrlKey: true, repeat: true }));
  });
  expect(screen.getByRole("link", { name: "Factory" }).textContent).toBe("TF");
});

test("the owner still sees the count after hiding the badge with the keys", async () => {
  renderBadge(waiting(2));
  await pressShortcut();
  await pressShortcut();
  expect(screen.getByRole("link", { name: "Factory, 2 need you" }).textContent).toBe("TF2");
});

test("the keys show no badge on a factory page", async () => {
  path.current = "/factory";
  renderBadge({ status: "signed out" });
  await pressShortcut();
  cleanup();

  path.current = "/";
  renderBadge({ status: "signed out" });
  expect(document.body.textContent).toBe("");
});

test("a browser that refuses storage still shows the badge until the page closes", async () => {
  vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
    throw new DOMException("The operation is insecure.", "SecurityError");
  });
  vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
    throw new DOMException("The operation is insecure.", "SecurityError");
  });
  renderBadge({ status: "signed out" });
  await pressShortcut();
  expect(screen.getByRole("link", { name: "Factory" }).textContent).toBe("TF");
});
