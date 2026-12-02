import type { Page } from "@playwright/test";

import { expect, test } from "./test";

/** An account of the stand-in GitHub, which the console signs in to outside production only (ARCHITECTURE.md, "Factory console"). */
type StandInAccount = "owner" | "owner-of-three";

/**
 * Presses "Sign in with GitHub" on a factory page and plays GitHub's sign-in page, which a test
 * cannot pass: it approves at once and returns a code for `account` with the state the app sent.
 * The app's own sign-in and return routes run as they do in production.
 */
async function signInToConsole(page: Page, account: StandInAccount) {
  await page.route((url) => url.pathname === "/factory/sign-in", async (route) => {
    const response = await route.fetch({ maxRedirects: 0 });
    const github = new URL(response.headers().location);
    const callback = new URL("/factory/callback", route.request().url());
    callback.searchParams.set("code", `stand-in-${account}`);
    callback.searchParams.set("state", github.searchParams.get("state") ?? "");
    await route.fulfill({ response, headers: { ...response.headers(), location: callback.href } });
  });
  await page.getByRole("button", { name: "Sign in with GitHub", exact: true }).click();
}

async function openSignedIn(page: Page, account: StandInAccount = "owner") {
  await page.goto("/factory");
  await signInToConsole(page, account);
  await expect(needsMe(page)).toBeVisible();
  // The page shows before React has hydrated it, and a button pressed before then does nothing.
  await page.waitForLoadState("networkidle");
}

// What the stand-in GitHub holds for its owner (src/domain/factory/stand-in.ts): four items that wait, four tickets in
// progress, no IN_PROGRESS_LIMIT, and two tickets merged today.
const PULL_REQUEST = {
  title: "Export the report as CSV",
  summary: "The report page gains an Export button that downloads the table as a CSV file.",
  tests: ["AC1: pressing Export downloads the report as CSV", "AC2: an empty report exports its header row alone"],
  preview: "https://stand-in-preview.vercel.app",
  url: "https://github.com/stand-in/repository/pull/101",
};
const IDEA = "Let a person share a report by link";

const needsMe = (page: Page) => page.getByRole("heading", { level: 1, name: "Needs me", exact: true });

test("signing in to the console with GitHub as the owner shows Needs me, with a card for each item that waits, named by its type", async ({ page }) => {
  await openSignedIn(page);

  await expect(page).toHaveURL("/factory");
  for (const [type, title] of [
    ["Pull requests", PULL_REQUEST.title],
    ["Ideas", IDEA],
    ["Flagged tickets", "Retry an export that times out"],
    ["Retro proposals", "Run the accessibility scan before review"],
  ]) {
    const cards = page.getByRole("region", { name: new RegExp(`^${type}`) }).getByRole("article");
    await expect(cards).toHaveCount(1);
    await expect(cards).toContainText(title);
  }
});

test('signed in to the console with three items waiting, any other page shows a "TF" badge of 3, which opens Needs me', async ({ page }) => {
  await openSignedIn(page, "owner-of-three");

  await page.goto("/");
  const badge = page.getByRole("link", { name: "Factory, 3 need you", exact: true });
  await expect(badge).toHaveText("TF3");

  await badge.click();
  await expect(needsMe(page)).toBeVisible();
  await expect(page).toHaveURL("/factory");
});

test("pressing a product pull request's card shows its summary, the acceptance tests it adds, a Preview button to its preview and a link to it on GitHub", async ({ page }) => {
  await openSignedIn(page);

  await page.getByRole("region", { name: /^Pull requests/ }).getByRole("link", { name: PULL_REQUEST.title }).click();

  await expect(page.getByRole("heading", { level: 1, name: PULL_REQUEST.title })).toBeVisible();
  await expect(page).toHaveURL("/factory/101");
  await expect(page.getByRole("region", { name: "Summary" })).toContainText(PULL_REQUEST.summary);
  await expect(page.getByRole("region", { name: /^Acceptance tests/ }).getByRole("listitem")).toHaveText(PULL_REQUEST.tests);
  await expect(page.getByRole("link", { name: "Preview", exact: true })).toHaveAttribute("href", PULL_REQUEST.preview);
  await expect(page.getByRole("link", { name: "Open on GitHub", exact: true })).toHaveAttribute("href", PULL_REQUEST.url);
});

test("pressing Approve on a pull request's card leaves my approving review on it, and it leaves Needs me", async ({ page }) => {
  await openSignedIn(page);
  const card = page.getByRole("article").filter({ hasText: PULL_REQUEST.title });

  await card.getByRole("button", { name: "Approve", exact: true }).click();

  await expect(card).toHaveCount(0);
  await expect(page.getByRole("region", { name: /^Pull requests/ })).toHaveCount(0);
  await expect(page.getByRole("article")).toHaveCount(3);
  // The stand-in keeps the owner's writes in a cookie, so Next.js renders the page again after the action, title last.
  await expect(page).toHaveTitle("Needs me");
});

test("sending a comment from an idea's detail page leaves my comment on it, and it leaves Needs me", async ({ page }) => {
  await openSignedIn(page);
  await page.getByRole("link", { name: IDEA, exact: true }).click();
  await expect(page.getByRole("heading", { level: 1, name: IDEA })).toBeVisible();

  await page.getByRole("button", { name: "Comment", exact: true }).click();
  await page.getByRole("textbox", { name: "Comment" }).fill("Go, in one slice.");
  await page.getByRole("main").getByRole("button", { name: "Send", exact: true }).click();

  await expect(page).toHaveURL("/factory");
  await expect(needsMe(page)).toBeVisible();
  await expect(page.getByRole("link", { name: IDEA, exact: true })).toHaveCount(0);
  await expect(page.getByRole("article")).toHaveCount(3);
  await expect(page).toHaveTitle("Needs me");
});

test("In progress, opened from the subnav, shows 4 of 5 slots in use and each ticket with its agent, pull request and time in progress", async ({ page }) => {
  await openSignedIn(page);

  await page.getByRole("navigation", { name: "Factory" }).getByRole("link", { name: "In progress", exact: true }).click();

  await expect(page.getByRole("heading", { level: 1, name: "In progress", exact: true })).toBeVisible();
  await expect(page).toHaveURL("/factory/in-progress");
  await expect(page.getByText("4 of 5 slots in use", { exact: true })).toBeVisible();
  const tickets = page.getByRole("article");
  await expect(tickets).toHaveCount(4);
  const ticket = tickets.filter({ hasText: "Show the report's total under its table" });
  await expect(ticket).toContainText("#106 · Esme · pull request #107 · in progress for 1d 3h");
  await expect(ticket.getByRole("link", { name: "pull request #107" })).toHaveAttribute("href", "https://github.com/stand-in/repository/pull/107");
});

test("Cost and time, opened from the subnav, shows each ticket merged today with its cost and time, each agent's sessions, turns and context, and this week's usage", async ({ page }) => {
  await openSignedIn(page);

  await page.getByRole("navigation", { name: "Factory" }).getByRole("link", { name: "Cost and time", exact: true }).click();

  await expect(page.getByRole("heading", { level: 1, name: "Cost and time", exact: true })).toBeVisible();
  await expect(page).toHaveURL("/factory/cost");
  await expect(page.getByRole("table", { name: /^Merged today/ }).getByRole("row")).toHaveText([
    /^Ticket\s*Cost\s*Time$/,
    /^#112 Retry the export when it times out\s*\$9\.84\s*2h 51m$/,
    /^#114 Name the export file after the report\s*\$1\.06\s*9m$/,
  ]);
  await expect(page.getByRole("table", { name: "Agents today" }).getByRole("row")).toHaveText([
    /^Agent\s*Sessions\s*Turns\s*Max context$/,
    /^Esme\s*2\s*130\s*184k tokens$/,
    /^Adam and Ryan\s*1\s*17\s*96k tokens$/,
  ]);
  await expect(page.getByRole("meter", { name: "This week" })).toHaveAttribute("aria-valuetext", "62% of the plan's weekly limit used, 38% left");
});

/** The operator's panel: beside the page on a wide screen, and on a phone the sheet its button opens. */
async function openOperator(page: Page) {
  if ((page.viewportSize()?.width ?? 0) >= 640) return page.getByRole("complementary", { name: "Operator" });
  await page.getByRole("button", { name: "Ask the operator", exact: true }).click();
  return page.getByRole("dialog", { name: "Operator" });
}

async function sendToOperator(page: Page, text: string) {
  const operator = await openOperator(page);
  await operator.getByRole("textbox", { name: "Message" }).fill(text);
  await operator.getByRole("button", { name: "Send", exact: true }).click();
  return operator;
}

// What the stand-in for the model answers a message, a few words at a time (src/domain/factory/stand-in-model.ts).
const STAND_IN_ANSWER = "This answer comes from the stand-in for the model, a few words at a time, as the Claude API streams one.";

test("a message sent to the operator shows in the panel, and its answer streams in under it as it is written", async ({ page }) => {
  await openSignedIn(page);

  const operator = await sendToOperator(page, "What waits for me?");

  const conversation = operator.getByRole("list", { name: "Conversation" });
  await expect(conversation.getByRole("listitem").first()).toHaveText("YouWhat waits for me?");
  // The first words show while the operator is still answering, before the rest arrive.
  await expect(conversation).toContainText("This answer comes");
  await expect(operator.getByText("The operator is answering", { exact: true })).toBeVisible();
  await expect(conversation.getByRole("listitem").nth(1)).toHaveText(`Operator${STAND_IN_ANSWER}`);
  await expect(operator.getByText("The operator is answering", { exact: true })).toHaveCount(0);
});

test("asked to file a ticket, the operator files it on GitHub and shows what it did, with the ticket's number and link", async ({ page }) => {
  await openSignedIn(page);

  const operator = await sendToOperator(page, "File a ticket: Export the report as PDF");

  // The stand-in for GitHub numbers the conversation #200 and the ticket #201.
  await expect(operator.getByRole("list", { name: "What the operator did" })).toHaveText("Filed #201: Export the report as PDF");
  await expect(operator.getByRole("link", { name: "https://github.com/stand-in/repository/issues/201" })).toBeVisible();
});

test("New conversation ends the conversation, and the next message opens another", async ({ page }) => {
  await openSignedIn(page);
  const operator = await sendToOperator(page, "What waits for me?");
  await expect(operator.getByRole("link", { name: "Open on GitHub" })).toHaveAttribute("href", "https://github.com/stand-in/repository/issues/200");
  await expect(operator.getByText("The operator is answering", { exact: true })).toHaveCount(0);

  await operator.getByRole("button", { name: "New conversation", exact: true }).click();

  await expect(operator.getByText("No messages yet.", { exact: true })).toBeVisible();
  await expect(operator.getByRole("link", { name: "Open on GitHub" })).toHaveCount(0);
  await operator.getByRole("textbox", { name: "Message" }).fill("And now?");
  await operator.getByRole("button", { name: "Send", exact: true }).click();
  await expect(operator.getByRole("link", { name: "Open on GitHub" })).toHaveAttribute("href", "https://github.com/stand-in/repository/issues/201");
});

test(`given I am not signed in to the console, when I press Cmd+. or Ctrl+. on a page of the product, then I see a "TF" badge, and following it takes me to the factory's sign-in`, async ({ page }) => {
  // The keys do nothing until React has hydrated the page.
  await page.goto("/", { waitUntil: "networkidle" });
  const badge = page.getByRole("link", { name: "Factory", exact: true });
  await expect(badge).toHaveCount(0);

  await page.keyboard.press("ControlOrMeta+.");
  await expect(badge).toHaveText("TF");

  await badge.click();
  await expect(page.getByRole("button", { name: "Sign in with GitHub", exact: true })).toBeVisible();
  await expect(page).toHaveURL("/factory");
});
