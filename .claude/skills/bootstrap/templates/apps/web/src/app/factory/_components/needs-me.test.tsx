// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { act, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { notFound } from "next/navigation";
import { type ReactNode, Suspense } from "react";
import { afterEach, expect, test, vi } from "vitest";

import { FactoryBadge } from "@/app/_components/factory-badge";
import { needsMeQuery } from "@/app/_components/needs-me-query";
import type { ActionAnswer, ActionKind, Item as WaitingItem, ItemAnswer, NeedsMe as NeedsMeAnswer } from "@/domain/factory";

import { Item } from "../[number]/_components/item";
import { itemQuery } from "../[number]/_components/item-query";
import { NeedsMe } from "./needs-me";

vi.mock("next/navigation", () => ({
  // As Next.js's own: an error whose digest its boundaries read.
  notFound: vi.fn(() => {
    throw Object.assign(new Error("NEXT_HTTP_ERROR_FALLBACK;404"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" });
  }),
  usePathname: () => "/",
  useRouter: () => ({ push: vi.fn() }),
}));

// The server action, which answers as the console's use case does.
const actOnItem = vi.hoisted(() => vi.fn<() => Promise<ActionAnswer>>());
vi.mock("@/app/factory/actions", () => ({ actOnItem }));

const ACTIONS: Record<WaitingItem["kind"], ActionKind[]> = {
  "pull request": ["approve", "request a change"],
  idea: ["approve", "comment"],
  "flagged ticket": ["comment"],
  "retro proposal": ["approve", "reject"],
};

const item = (kind: WaitingItem["kind"], number: number): WaitingItem => ({
  kind,
  number,
  title: `Item ${number}`,
  summary: [`What item ${number} asks.`],
  url: `https://github.com/o/r/issues/${number}`,
  actions: ACTIONS[kind],
});
const ITEMS = [item("pull request", 1), item("idea", 2)];

/** Renders `page` with the query cache already holding `answers`, as the server hands them over. */
function renderWith(page: ReactNode, answers: [readonly unknown[], NeedsMeAnswer | ItemAnswer][]) {
  // No retry, and nothing stale: a test asks again only as the page itself does.
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  for (const [key, answer] of answers) queryClient.setQueryData(key, answer);
  return render(
    <QueryClientProvider client={queryClient}>
      <Suspense fallback="Loading">{page}</Suspense>
    </QueryClientProvider>,
  );
}

const answering = (...answers: NeedsMeAnswer[]) => {
  const route = vi.fn(async () => Response.json(answers.length > 1 ? answers.shift() : answers[0]));
  vi.stubGlobal("fetch", route);
  return route;
};

afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

test('signed out of the console, a factory page says what the console is and who may sign in, with a "Sign in with GitHub" button and nothing of the factory', () => {
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "signed out" }]]);

  expect(screen.getByRole("button", { name: "Sign in with GitHub" }).closest("form")?.getAttribute("action")).toBe("/factory/sign-in");
  expect(screen.queryByRole("navigation")).toBeNull();
  expect(screen.getAllByRole("heading").map((heading) => heading.textContent)).toEqual(["Factory console"]);
  expect(document.body.textContent).toBe(
    "Factory consoleIt shows what waits for this product's owner and what its factory is building. Only the GitHub account that owns the product's repository can sign in.Sign in with GitHub",
  );
});

test("with GitHub unreachable, a factory page says GitHub could not be read, and Retry reads GitHub again", async () => {
  const route = answering({ status: "ok", items: ITEMS });
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "unreachable" }]]);
  expect(screen.getByRole("alert").textContent).toBe("GitHub could not be read.");

  await userEvent.click(screen.getByRole("button", { name: "Retry" }));

  expect(route).toHaveBeenCalledWith("/api/factory/needs-me");
  expect(await screen.findAllByRole("article")).toHaveLength(2);
  expect(screen.queryByRole("alert")).toBeNull();
});

test("with nothing waiting, Needs me says nothing needs me, and the badge shows no count", () => {
  renderWith(
    <>
      <NeedsMe />
      <FactoryBadge />
    </>,
    [[needsMeQuery.queryKey, { status: "ok", items: [] }]],
  );

  expect(screen.getByText("Nothing needs you.")).toBeTruthy();
  expect(screen.queryAllByRole("article")).toHaveLength(0);
  expect(screen.getByText(/^TF/).textContent).toBe("TF");
});

test("each factory page shows the subnav and a breadcrumb from Factory to that page", () => {
  const detail: ItemAnswer = { status: "ok", item: { ...item("idea", 2), product: null }, waiting: 2 };
  renderWith(
    <>
      <NeedsMe />
      <Item number={2} />
    </>,
    [
      [needsMeQuery.queryKey, { status: "ok", items: ITEMS }],
      [itemQuery(2).queryKey, detail],
    ],
  );

  const [needsMe, itemPage] = screen.getAllByRole("main");
  for (const [page, crumbs] of [
    [needsMe, ["Factory", "Needs me"]],
    [itemPage, ["Factory", "Needs me", "Idea #2"]],
  ] as const) {
    const pageAndNav = page.parentElement!;
    expect(within(within(pageAndNav).getByRole("navigation", { name: "Factory" })).getByRole("link", { name: /^Needs me/ }).getAttribute("href")).toBe("/factory");
    const breadcrumb = within(pageAndNav).getByRole("navigation", { name: "breadcrumb" });
    expect(within(breadcrumb).getAllByRole("listitem").map((crumb) => crumb.textContent).filter(Boolean)).toEqual(crumbs);
    expect(within(breadcrumb).getByRole("link", { name: "Factory" }).getAttribute("href")).toBe("/factory");
  }
});

test("when an item stops waiting, a minute later its card is gone and the count drops by one", async () => {
  // Time runs on as well, for the timers happy-dom reads a response's body on.
  vi.useFakeTimers({ shouldAdvanceTime: true });
  answering({ status: "ok", items: [ITEMS[0]] });
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "ok", items: ITEMS }]]);
  const count = () => within(screen.getByRole("navigation", { name: "Factory" })).getByRole("link", { name: /^Needs me/ }).textContent;
  expect(screen.getAllByRole("article")).toHaveLength(2);
  expect(count()).toBe("Needs me2");

  await act(() => vi.advanceTimersByTimeAsync(60_000));

  await waitFor(() => expect(screen.getAllByRole("article")).toHaveLength(1));
  expect(screen.queryByText("Item 2")).toBeNull();
  expect(count()).toBe("Needs me1");
});

const card = (title: string) => within(screen.getByRole("article", { name: title }));

test("when GitHub refuses an action, a line says so, the item stays on Needs me and the text written is kept", async () => {
  actOnItem.mockResolvedValue({ status: "refused" });
  answering({ status: "ok", items: ITEMS });
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "ok", items: ITEMS }]]);

  await userEvent.click(card("Item 1").getByRole("button", { name: "Request a change" }));
  await userEvent.type(card("Item 1").getByRole("textbox", { name: "What to change" }), "Name the button Export.");
  await userEvent.click(card("Item 1").getByRole("button", { name: "Send" }));

  expect((await card("Item 1").findByRole("alert")).textContent).toBe("GitHub refused this action.");
  expect(screen.getAllByRole("article")).toHaveLength(2);
  expect(card("Item 1").getByRole<HTMLTextAreaElement>("textbox", { name: "What to change" }).value).toBe("Name the button Export.");
});

test("keeps the text written and says to sign in again when the sign-in expired", async () => {
  actOnItem.mockResolvedValue({ status: "signed out" });
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "ok", items: ITEMS }]]);

  await userEvent.click(card("Item 2").getByRole("button", { name: "Comment" }));
  await userEvent.type(card("Item 2").getByRole("textbox", { name: "Comment" }), "Go.");
  await userEvent.click(card("Item 2").getByRole("button", { name: "Send" }));

  expect((await card("Item 2").findByRole("alert")).textContent).toBe("Your sign-in expired. Sign in again to make this action.");
  expect(card("Item 2").getByRole<HTMLTextAreaElement>("textbox", { name: "Comment" }).value).toBe("Go.");
});

test("Cancel moves focus back to the button that opened the text box, each time", async () => {
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "ok", items: ITEMS }]]);

  for (let round = 0; round < 2; round++) {
    await userEvent.click(card("Item 2").getByRole("button", { name: "Comment" }));
    await userEvent.click(card("Item 2").getByRole("button", { name: "Cancel" }));
    expect(document.activeElement).toBe(card("Item 2").getByRole("button", { name: "Comment" }));
  }
});

test("Comment and Request a change cannot be sent while their text box is empty", async () => {
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "ok", items: ITEMS }]]);

  for (const [title, open, box] of [
    ["Item 1", "Request a change", "What to change"],
    ["Item 2", "Comment", "Comment"],
  ]) {
    await userEvent.click(card(title).getByRole("button", { name: open }));
    const send = card(title).getByRole<HTMLButtonElement>("button", { name: "Send" });
    expect(send.disabled).toBe(true);
    await userEvent.type(card(title).getByRole("textbox", { name: box }), "   ");
    expect(send.disabled).toBe(true);
    await userEvent.type(card(title).getByRole("textbox", { name: box }), "Go.");
    expect(send.disabled).toBe(false);
  }
});

test("says GitHub could not be reached when the action does not return", async () => {
  actOnItem.mockRejectedValue(new Error("Failed to fetch"));
  renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "ok", items: ITEMS }]]);

  await userEvent.click(card("Item 2").getByRole("button", { name: "Approve" }));

  expect((await card("Item 2").findByRole("alert")).textContent).toBe("GitHub could not be reached.");
  expect(screen.getAllByRole("article")).toHaveLength(2);
});

test("shows the not-found page to an account that is not the owner", () => {
  vi.spyOn(console, "error").mockImplementation(() => {});
  // React reports what no boundary in the test caught, where Next.js's not-found boundary would catch it.
  vi.spyOn(window, "dispatchEvent").mockImplementation(() => true);
  try {
    renderWith(<NeedsMe />, [[needsMeQuery.queryKey, { status: "not found" }]]);
  } catch {}
  expect(notFound).toHaveBeenCalled();
  expect(screen.queryByRole("heading")).toBeNull();
});
