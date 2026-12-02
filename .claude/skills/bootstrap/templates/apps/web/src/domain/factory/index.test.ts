import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { actOnItem, finishSignIn, getCostAndTime, getInProgress, getItem, getNeedsMe, startSignIn } from "./index";

// The browser's cookies, as Next.js hands them to the server.
const jar = vi.hoisted(() => new Map<string, string>());
vi.mock("next/headers", () => ({
  cookies: async () => ({
    get: (name: string) => (jar.has(name) ? { name, value: jar.get(name) } : undefined),
    set: (name: string, value: string) => void jar.set(name, value),
    delete: (name: string) => void jar.delete(name),
  }),
}));

const OWNER = "the-owner";
const HEAD = "head-commit";
const API = "https://api.github.com";

type Review = { author: { login: string }; state: string; commit: { oid: string } };
type Comment = { author: { login: string }; body: string };

const pullRequest = (number: number, reviews: Review[] = [], body = `Closes #${number - 1}\n\nWhat this pull request changes.`) => ({
  number,
  title: `Pull request ${number}`,
  body,
  url: `https://github.com/o/r/pull/${number}`,
  headRefOid: HEAD,
  reviews: { nodes: reviews },
});
const issue = (number: number, labels: string[], latest?: Comment, body = "## Change\nWhat the issue asks.") => ({
  number,
  title: `Issue ${number}`,
  body,
  url: `https://github.com/o/r/issues/${number}`,
  labels: { nodes: labels.map((name) => ({ name })) },
  comments: { nodes: latest ? [latest] : [] },
});
const review = (login: string, oid: string, state = "APPROVED"): Review => ({ author: { login }, state, commit: { oid } });
const proposal: Comment = { author: { login: "claude" }, body: "## Should it be built\nYes.\n\n## Building\nThe idea, in slices." };

type Repository = { permission?: string; pullRequests?: ReturnType<typeof pullRequest>[]; issues?: ReturnType<typeof issue>[] };

/** GitHub's answers: `graphql` to the list Needs me reads, `rest` to a path of the REST API, as JSON or as a whole response. */
function github({ graphql = repository({}) as object, rest = {} as Record<string, unknown>, status = 200 } = {}) {
  const answer = vi.fn(async (url: string | URL, init?: RequestInit) => {
    const address = String(url);
    if (address === "https://github.com/login/oauth/access_token") return Response.json({ access_token: "user-token", expires_in: 28_800 });
    if (status !== 200) return new Response(null, { status });
    if (address === `${API}/graphql`) return Response.json(graphql);
    const path = address.slice(API.length).replace(/\?.*$/, "");
    if (!(path in rest)) return new Response(null, { status: 404, statusText: String(init?.method) });
    return rest[path] instanceof Response ? rest[path] : Response.json(rest[path]);
  });
  vi.stubGlobal("fetch", answer);
  return answer;
}

// As GitHub answers the console's query: the open issues with each label, in a list of their own.
function repository({ permission = "ADMIN", pullRequests = [], issues = [] }: Repository) {
  const labelled = (label: string) => ({ nodes: issues.filter((issue) => issue.labels.nodes.some(({ name }) => name === label)) });
  return {
    data: {
      viewer: { login: OWNER },
      repository: { viewerPermission: permission, pullRequests: { nodes: pullRequests }, needsHuman: labelled("needs-human"), proposals: labelled("proposal"), ideas: labelled("idea") },
    },
  };
}

/** What the console asked GitHub to change: each request that is not a read, as method, path and body. */
const writes = (asked: ReturnType<typeof github>) =>
  asked.mock.calls
    .filter(([url, init]) => init?.method !== "GET" && String(url).startsWith(`${API}/repos/`))
    .map(([url, init]) => [init?.method, String(url).slice(API.length), JSON.parse(String(init?.body))]);

async function signIn() {
  const state = new URL(await startSignIn()).searchParams.get("state");
  expect(await finishSignIn("a-code", state)).toBe(true);
}

beforeEach(() => {
  jar.clear();
  vi.stubEnv("VERCEL_ENV", "production");
  vi.stubEnv("CONSOLE_GITHUB_CLIENT_ID", "client-id");
  vi.stubEnv("CONSOLE_GITHUB_CLIENT_SECRET", "client-secret");
  vi.stubEnv("CONSOLE_COOKIE_SECRET", "a secret of this deployment");
  vi.stubEnv("VERCEL_GIT_REPO_OWNER", "o");
  vi.stubEnv("VERCEL_GIT_REPO_SLUG", "r");
  vi.spyOn(console, "error").mockImplementation(() => {});
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe("signing in to the console", () => {
  it("sends the owner to GitHub with the app's client ID and keeps no token in the browser's cookie as written", async () => {
    github();
    const address = new URL(await startSignIn());
    expect(`${address.origin}${address.pathname}`).toBe("https://github.com/login/oauth/authorize");
    expect(address.searchParams.get("client_id")).toBe("client-id");

    expect(await finishSignIn("a-code", address.searchParams.get("state"))).toBe(true);
    expect([...jar.values()].join()).not.toContain("user-token");
  });

  it("refuses a return whose state is not the one the sign-in sent", async () => {
    github();
    await startSignIn();
    expect(await finishSignIn("a-code", "another-state")).toBe(false);
    expect(await getNeedsMe()).toEqual({ status: "signed out" });
  });

  it("answers signed out to a visitor with no console cookie, asking GitHub nothing", async () => {
    const asked = github();
    expect(await getNeedsMe()).toEqual({ status: "signed out" });
    expect(asked).not.toHaveBeenCalled();
  });

  it("takes no code of the stand-in GitHub in production", async () => {
    const asked = github();
    const state = new URL(await startSignIn()).searchParams.get("state");
    await finishSignIn("stand-in-owner", state);
    expect(asked).toHaveBeenCalledWith("https://github.com/login/oauth/access_token", expect.anything());
  });
});

describe("what needs the owner", () => {
  it("to an account without admin rights on the repository, Needs me and an item's detail are not found", async () => {
    github({ graphql: repository({ permission: "WRITE", issues: [issue(5, ["proposal"])] }) });
    await signIn();

    expect(await getNeedsMe()).toEqual({ status: "not found" });
    expect(await getItem(5)).toEqual({ status: "not found" });
  });

  it("once GitHub no longer takes the owner's token, the console answers signed out", async () => {
    github({ status: 401 });
    await signIn();

    expect(await getNeedsMe()).toEqual({ status: "signed out" });
    expect(await getItem(5)).toEqual({ status: "signed out" });
  });

  it("answers unreachable when GitHub fails or never answers", async () => {
    github({ status: 502 });
    await signIn();
    expect(await getNeedsMe()).toEqual({ status: "unreachable" });

    vi.useFakeTimers();
    vi.stubGlobal("fetch", (_url: string, init: RequestInit) => new Promise((_, reject) => init.signal?.addEventListener("abort", () => reject(new Error("aborted")))));
    const answer = getNeedsMe();
    await vi.advanceTimersByTimeAsync(5_000);
    expect(await answer).toEqual({ status: "unreachable" });
  });

  it("lists a pull request, flagged ticket, retro proposal and idea that wait, and none once reviewed, answered or ready", async () => {
    const waiting = repository({
      pullRequests: [pullRequest(1, [review("someone-else", HEAD), review(OWNER, "an-older-commit"), review(OWNER, HEAD, "PENDING")])],
      issues: [
        issue(2, ["needs-human", "idea"], { author: { login: "claude" }, body: "Answer: wait or retry?" }),
        issue(3, ["proposal"]),
        issue(4, ["idea"], proposal),
      ],
    });
    github({ graphql: waiting });
    await signIn();
    const listed = await getNeedsMe();
    expect(listed.status === "ok" && listed.items.map(({ kind, number }) => [kind, number])).toEqual([
      ["pull request", 1],
      ["flagged ticket", 2],
      ["retro proposal", 3],
      ["idea", 4],
    ]);

    github({
      graphql: repository({
        pullRequests: [pullRequest(1, [review(OWNER, HEAD, "CHANGES_REQUESTED")])],
        issues: [
          issue(2, ["needs-human"], { author: { login: OWNER }, body: "Retry." }),
          issue(3, ["proposal", "ready"]),
          issue(4, ["idea", "ready"], proposal),
          issue(6, ["idea"], { author: { login: OWNER }, body: "Go." }),
        ],
      }),
    });
    expect(await getNeedsMe()).toEqual({ status: "ok", items: [] });
  });

  it("summarises each item by what it says to the owner", async () => {
    github({
      graphql: repository({
        pullRequests: [pullRequest(1, [], "Closes #9\n\nThe report gains an Export button.\n\nDiffers from the ticket: none.\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)")],
        issues: [issue(2, ["needs-human"], { author: { login: "claude" }, body: "Answer one question.\n\nWait, or retry?" }), issue(3, ["proposal"], undefined, "Choose one.\n\n## Change\nRun the scan first.\n\n## How we will know it works\nIt passes."), issue(4, ["idea"], proposal)],
      }),
    });
    await signIn();
    const listed = await getNeedsMe();
    expect(listed.status === "ok" && listed.items.map(({ summary }) => summary)).toEqual([
      ["The report gains an Export button.", "Differs from the ticket: none."],
      ["Answer one question.", "Wait, or retry?"],
      ["Run the scan first."],
      ["The idea, in slices."],
    ]);
  });
});

describe("an item's detail", () => {
  const spec = "apps/web/e2e/acceptance/9-export-report.spec.ts";
  const files = (...changed: { filename: string; status: string; patch?: string }[]) => changed;

  it("gives a product pull request its preview and the acceptance tests it adds", async () => {
    github({
      graphql: repository({ pullRequests: [pullRequest(1)] }),
      rest: {
        "/repos/o/r/pulls/1/files": files(
          { filename: "apps/web/src/app/report/page.tsx", status: "modified" },
          { filename: spec, status: "added", patch: '@@ -0,0 +1,4 @@\n+test("AC1: pressing Export downloads the report", async () => {});\n+test(\n+  "AC2: an empty report exports its header row alone",\n+  async () => {});' },
          { filename: "apps/web/e2e/acceptance/4-older.spec.ts", status: "modified", patch: '+test("AC9: an older test", async () => {});' },
        ),
        "/repos/o/r/issues/1/comments": [
          { user: { login: "vercel" }, updated_at: "2026-12-01T12:00:00Z", body: "https://someone-else.vercel.app" },
          { user: { login: "vercel[bot]" }, updated_at: "2026-12-01T11:00:00Z", body: "[vc]: #abc\n| Preview | [Visit](https://r-git-feat-o.vercel.app) |" },
          // Vercel's newer comment says a deployment was skipped; it edits the older one with each preview.
          { user: { login: "vercel[bot]" }, updated_at: "2026-12-01T10:00:00Z", body: "Deployment skipped." },
        ],
      },
    });
    await signIn();

    const answer = await getItem(1);
    expect(answer.status === "ok" && { product: answer.item.product, waiting: answer.waiting }).toEqual({
      product: { preview: "https://r-git-feat-o.vercel.app", acceptanceTests: [{ path: spec, titles: ["AC1: pressing Export downloads the report", "AC2: an empty report exports its header row alone"] }] },
      waiting: 1,
    });
  });

  it("a pull request that changes nothing in apps/ has no preview and no acceptance tests", async () => {
    github({
      graphql: repository({ pullRequests: [pullRequest(1)] }),
      rest: { "/repos/o/r/pulls/1/files": files({ filename: ".tinyfactory/scripts/in-progress.sh", status: "modified" }), "/repos/o/r/issues/1/comments": [] },
    });
    await signIn();

    const answer = await getItem(1);
    expect(answer.status === "ok" && answer.item).toMatchObject({ kind: "pull request", number: 1, product: null });
  });

  it("is not found for an item that does not wait", async () => {
    github({ graphql: repository({ issues: [issue(3, ["proposal", "ready"])] }) });
    await signIn();
    expect(await getItem(3)).toEqual({ status: "not found" });
  });
});

describe("acting on an item", () => {
  const ticket = issue(2, ["needs-human"], { author: { login: "claude" }, body: "Answer: wait or retry?" });
  const idea = issue(4, ["idea"], proposal);

  it("Request a change sends GitHub a \"Request changes\" review with the owner's text, and the pull request leaves Needs me", async () => {
    const asked = github({ graphql: repository({ pullRequests: [pullRequest(1)] }), rest: { "/repos/o/r/pulls/1/reviews": {} } });
    await signIn();

    expect(await actOnItem(1, { kind: "request a change", text: "Name the button Export." })).toEqual({ status: "done" });
    expect(writes(asked)).toEqual([["POST", "/repos/o/r/pulls/1/reviews", { event: "REQUEST_CHANGES", body: "Name the button Export." }]]);

    github({ graphql: repository({ pullRequests: [pullRequest(1, [review(OWNER, HEAD, "CHANGES_REQUESTED")])] }) });
    expect(await getNeedsMe()).toEqual({ status: "ok", items: [] });
  });

  it("approves a pull request with an approving review", async () => {
    const asked = github({ graphql: repository({ pullRequests: [pullRequest(1)] }), rest: { "/repos/o/r/pulls/1/reviews": {} } });
    await signIn();

    expect(await actOnItem(1, { kind: "approve" })).toEqual({ status: "done" });
    expect(writes(asked)).toEqual([["POST", "/repos/o/r/pulls/1/reviews", { event: "APPROVE" }]]);
  });

  it("Approve labels an idea ready on GitHub, and it leaves Needs me", async () => {
    const asked = github({ graphql: repository({ issues: [idea] }), rest: { "/repos/o/r/issues/4/labels": [] } });
    await signIn();

    expect(await actOnItem(4, { kind: "approve" })).toEqual({ status: "done" });
    expect(writes(asked)).toEqual([["POST", "/repos/o/r/issues/4/labels", { labels: ["ready"] }]]);

    github({ graphql: repository({ issues: [issue(4, ["idea", "ready"], proposal)] }) });
    expect(await getNeedsMe()).toEqual({ status: "ok", items: [] });
  });

  it("a flagged ticket takes Comment alone, which posts the owner's comment on GitHub, and it leaves Needs me", async () => {
    const asked = github({ graphql: repository({ issues: [ticket] }), rest: { "/repos/o/r/issues/2/comments": {} } });
    await signIn();
    const listed = await getNeedsMe();
    expect(listed.status === "ok" && listed.items.map(({ actions }) => actions)).toEqual([["comment"]]);

    expect(await actOnItem(2, { kind: "approve" })).toEqual({ status: "not found" });
    expect(await actOnItem(2, { kind: "comment", text: "Retry for a minute." })).toEqual({ status: "done" });
    expect(writes(asked)).toEqual([["POST", "/repos/o/r/issues/2/comments", { body: "Retry for a minute." }]]);

    github({ graphql: repository({ issues: [issue(2, ["needs-human"], { author: { login: OWNER }, body: "Retry for a minute." })] }) });
    expect(await getNeedsMe()).toEqual({ status: "ok", items: [] });
  });

  it("Approve labels a retro proposal ready on GitHub, and it leaves Needs me", async () => {
    const asked = github({ graphql: repository({ issues: [issue(3, ["proposal"])] }), rest: { "/repos/o/r/issues/3/labels": [] } });
    await signIn();

    expect(await actOnItem(3, { kind: "approve" })).toEqual({ status: "done" });
    expect(writes(asked)).toEqual([["POST", "/repos/o/r/issues/3/labels", { labels: ["ready"] }]]);

    github({ graphql: repository({ issues: [issue(3, ["proposal", "ready"])] }) });
    expect(await getNeedsMe()).toEqual({ status: "ok", items: [] });
  });

  it("Reject closes a retro proposal on GitHub as not planned, and it leaves Needs me", async () => {
    const asked = github({ graphql: repository({ issues: [issue(3, ["proposal"])] }), rest: { "/repos/o/r/issues/3": {} } });
    await signIn();

    expect(await actOnItem(3, { kind: "reject" })).toEqual({ status: "done" });
    expect(writes(asked)).toEqual([["PATCH", "/repos/o/r/issues/3", { state: "closed", state_reason: "not_planned" }]]);

    // GitHub lists open issues alone.
    github({ graphql: repository({ issues: [] }) });
    expect(await getNeedsMe()).toEqual({ status: "ok", items: [] });
  });

  it("answers refused when GitHub refuses the action, and unreachable when it does not answer", async () => {
    github({ graphql: repository({ issues: [idea] }), rest: { "/repos/o/r/issues/4/comments": new Response(null, { status: 422 }), "/repos/o/r/issues/4/labels": new Response(null, { status: 502 }) } });
    await signIn();

    expect(await actOnItem(4, { kind: "comment", text: "Go." })).toEqual({ status: "refused" });
    expect(await actOnItem(4, { kind: "approve" })).toEqual({ status: "unreachable" });
  });

  it("refuses an action with no text or of no kind, and finds no item waiting for an action its type does not take, asking GitHub to change nothing", async () => {
    const asked = github({ graphql: repository({ issues: [idea] }) });
    await signIn();

    expect(await actOnItem(4, { kind: "comment", text: "  " })).toEqual({ status: "refused" });
    expect(await actOnItem(4, { kind: "reject" })).toEqual({ status: "not found" });
    expect(await actOnItem(4, { kind: "merge" })).toEqual({ status: "refused" });
    expect(await actOnItem(5, { kind: "approve" })).toEqual({ status: "not found" });
    expect(writes(asked)).toEqual([]);
  });

  it("answers signed out to a visitor with no console cookie", async () => {
    github();
    expect(await actOnItem(4, { kind: "approve" })).toEqual({ status: "signed out" });
  });
});

// As GitHub answers the In progress query: a ticket, and a pull request the factory's app opened for one.
const ticket = (number: number, labels: string[] = ["in-progress"], since = "2026-12-01T08:57:00Z") => ({
  number,
  title: `Ticket ${number}`,
  url: `https://github.com/o/r/issues/${number}`,
  labels: { nodes: labels.map((name) => ({ name })) },
  timelineItems: { nodes: [{ createdAt: "2026-11-20T00:00:00Z", label: { name: "in-progress" } }, { createdAt: since, label: { name: "in-progress" } }, { createdAt: since, label: { name: "initiative" } }] },
});
type Ticket = ReturnType<typeof ticket>;
const factoryPullRequest = (number: number, closes: Ticket | null, { draft = false, labels = [] as string[], author = "claude" } = {}) => ({
  number,
  title: `Pull request ${number}`,
  url: `https://github.com/o/r/pull/${number}`,
  isDraft: draft,
  headRefName: closes ? `feat/${closes.number}-a-slug` : "chore/no-ticket",
  author: { login: author },
  labels: { nodes: labels.map((name) => ({ name })) },
  closingIssuesReferences: { nodes: closes ? [closes] : [] },
});
const inProgress = ({ permission = "ADMIN", issues = [] as Ticket[], pullRequests = [] as ReturnType<typeof factoryPullRequest>[] }) => ({
  data: { repository: { viewerPermission: permission, inProgress: { nodes: issues }, pullRequests: { nodes: pullRequests } } },
});
const LIMIT = "/repos/o/r/actions/variables/IN_PROGRESS_LIMIT";
// The workflow runs in progress on pull requests, each with the branch it runs on.
const runsInProgress = (...runs: [string, string][]) => ({ "/repos/o/r/actions/runs": { workflow_runs: runs.map(([name, branch]) => ({ name, head_branch: branch })) } });

describe("what is in progress", () => {
  beforeEach(() => vi.useFakeTimers({ now: new Date("2026-12-02T12:00:00Z"), toFake: ["Date"] }));

  it("with the repository variable at six and four tickets in progress, answers six slots and the four tickets", async () => {
    github({ graphql: inProgress({ issues: [ticket(1), ticket(2), ticket(3), ticket(4)] }), rest: { [LIMIT]: { name: "IN_PROGRESS_LIMIT", value: "6" }, ...runsInProgress() } });
    await signIn();

    const answer = await getInProgress();
    expect(answer.status === "ok" && [answer.limit, answer.tickets.map((held) => held.number)]).toEqual([6, [1, 2, 3, 4]]);
  });

  it("lists the tickets that hold a slot as in-progress.sh does, each with its agent, pull request and time since it got in-progress", async () => {
    const reviewed = ticket(20);
    const waiting = ticket(30, []);
    const readyAgain = ticket(40, ["ready"]);
    const leftUnfinished = ticket(50, []);
    github({
      graphql: inProgress({
        issues: [ticket(10, ["in-progress", "factory"]), reviewed, ticket(60, ["in-progress", "research"])],
        pullRequests: [
          factoryPullRequest(21, reviewed),
          factoryPullRequest(31, waiting, { labels: ["needs-human"] }),
          factoryPullRequest(41, readyAgain, { draft: true }),
          factoryPullRequest(51, leftUnfinished, { draft: true }),
          factoryPullRequest(70, null),
          factoryPullRequest(80, ticket(81), { author: "someone" }),
        ],
      }),
      rest: runsInProgress(["ci", "feat/20-a-slug"], ["ci", "feat/50-a-slug"], ["fix", "feat/10-a-slug"]),
    });
    await signIn();

    const pullRequest = (number: number) => ({ number, url: `https://github.com/o/r/pull/${number}` });
    const held = (number: number, agent: string, pull: ReturnType<typeof pullRequest> | null) => ({ number, title: `Ticket ${number}`, url: `https://github.com/o/r/issues/${number}`, agent, pullRequest: pull, seconds: 97_380 });
    expect(await getInProgress()).toEqual({
      status: "ok",
      limit: 5,
      tickets: [
        held(10, "Fred", null),
        held(20, "Adam and Ryan", pullRequest(21)),
        held(50, "Esme", pullRequest(51)),
        held(60, "Rosa", null),
        { number: null, title: "Pull request 70", url: "https://github.com/o/r/pull/70", agent: null, pullRequest: pullRequest(70), seconds: null },
      ],
    });
  });

  it("is not found to an account without admin rights, and signed out to a visitor with no console cookie", async () => {
    github({ graphql: inProgress({ permission: "WRITE", issues: [ticket(1)] }) });
    expect(await getInProgress()).toEqual({ status: "signed out" });
    await signIn();
    expect(await getInProgress()).toEqual({ status: "not found" });
  });

  it("answers unreachable when GitHub fails", async () => {
    github({ status: 502 });
    await signIn();
    expect(await getInProgress()).toEqual({ status: "unreachable" });
  });
});

// A line of the factory's record on the `sessions` branch, for a merged ticket.
type Session = { role: string; turns: number; context_tokens?: number | null; weekly_utilization?: number | null; weekly_utilization_at?: string | null };
const measure = (issue: number, mergedAt: string, costUsd: number, agents?: Session[]) =>
  JSON.stringify({ pr: issue + 1, issue, title: `feat: ticket ${issue}`, merged_at: mergedAt, cost_usd: costUsd, seconds: 3_660, ...(agents && { agents }) });
const MEASURES = "/repos/o/r/contents/measures.jsonl";
const record = (...lines: string[]) => ({ graphql: { data: { repository: { viewerPermission: "ADMIN" } } }, rest: { [MEASURES]: new Response(`${lines.join("\n")}\n`) } });

describe("cost and time", () => {
  beforeEach(() => vi.useFakeTimers({ now: new Date("2026-12-02T12:00:00Z"), toFake: ["Date"] }));

  it("answers each ticket merged today with its cost and time, each agent's sessions, turns and context, and the week's spend", async () => {
    github(
      record(
        measure(1, "2026-12-02T08:00:00Z", 2.25, [
          { role: "esme", turns: 30, context_tokens: 90_000 },
          { role: "review", turns: 10, context_tokens: 50_000 },
        ]),
        measure(3, "2026-12-02T10:00:00Z", 4.5, [{ role: "esme-fix", turns: 5, context_tokens: 120_000 }]),
        measure(5, "2026-12-02T11:00:00Z", 1),
        measure(7, "2026-11-30T00:00:00Z", 10),
        measure(9, "2026-11-29T23:59:59Z", 100),
      ),
    );
    await signIn();

    const merged = (number: number, costUsd: number) => ({ number, title: `Ticket ${number}`, url: `https://github.com/o/r/issues/${number}`, costUsd, seconds: 3_660 });
    expect(await getCostAndTime()).toEqual({
      status: "ok",
      spentUsd: 7.75,
      merged: [merged(3, 4.5), merged(1, 2.25), merged(5, 1)],
      agents: [
        { agent: "Esme", sessions: 2, turns: 35, contextTokens: 120_000 },
        { agent: "Adam and Ryan", sessions: 1, turns: 10, contextTokens: 50_000 },
      ],
      week: { spentUsd: 17.75, utilization: null },
    });
  });

  it("the week's usage is its share of the plan's weekly limit as the latest session recorded it, or none when no session did", async () => {
    const at = (time: string, utilization: number | null = 0.4): Session => ({ role: "esme", turns: 1, weekly_utilization: utilization, weekly_utilization_at: time });
    github(
      record(
        measure(1, "2026-12-02T08:00:00Z", 1, [at("2026-12-02T07:59:00Z", 0.62), at("2026-12-02T07:00:00Z", 0.6)]),
        measure(3, "2026-12-01T08:00:00Z", 1, [at("2026-12-02T07:30:00Z", 0.61), at("2026-12-01T07:59:00Z", null)]),
      ),
    );
    await signIn();
    const week = async () => {
      const answer = await getCostAndTime();
      return answer.status === "ok" && answer.week;
    };
    expect(await week()).toEqual({ spentUsd: 2, utilization: 0.62 });

    github(record(measure(1, "2026-12-02T08:00:00Z", 1, [{ role: "esme", turns: 1, weekly_utilization: null, weekly_utilization_at: null }]), measure(3, "2026-12-01T08:00:00Z", 1)));
    expect(await week()).toEqual({ spentUsd: 2, utilization: null });
  });

  it("a ticket merged before midnight UTC is not listed the next day", async () => {
    vi.setSystemTime(new Date("2026-12-02T00:30:00Z"));
    github(record(measure(1, "2026-12-01T23:59:59Z", 3, [{ role: "esme", turns: 1 }]), measure(3, "2026-12-02T00:00:00Z", 1)));
    await signIn();

    const answer = await getCostAndTime();
    expect(answer.status === "ok" && [answer.merged.map((merged) => merged.number), answer.spentUsd, answer.agents]).toEqual([[3], 1, []]);
  });

  it("answers nothing merged when the repository has no record yet", async () => {
    github({ graphql: record().graphql });
    await signIn();
    expect(await getCostAndTime()).toEqual({ status: "ok", spentUsd: 0, merged: [], agents: [], week: { spentUsd: 0, utilization: null } });
  });

  it("is not found to an account without admin rights, and unreachable when GitHub fails", async () => {
    github({ ...record(), graphql: { data: { repository: { viewerPermission: "WRITE" } } } });
    await signIn();
    expect(await getCostAndTime()).toEqual({ status: "not found" });

    github({ status: 502 });
    expect(await getCostAndTime()).toEqual({ status: "unreachable" });
  });
});
