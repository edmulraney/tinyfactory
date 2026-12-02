import { cookies } from "next/headers";

/**
 * A stand-in for GitHub, for the tests, which cannot pass GitHub's sign-in page: it answers the
 * calls the console makes as GitHub does, for two accounts that are the repository's admin. A test
 * signs in by returning to `/factory/callback` with the code `stand-in-<account>`. The console
 * calls it in place of GitHub for a code or token that starts with `STAND_IN_PREFIX`, and never in
 * production (ARCHITECTURE.md, "Factory console").
 *
 * What the owner changes is kept in the browser's cookie, so each test's browser holds its own
 * GitHub, whichever server instance answers it. A write made once a response has begun to stream, as the operator's
 * are, is answered and not kept: a cookie can no longer be set then.
 */
export const STAND_IN_PREFIX = "stand-in-";
const TOKEN_PREFIX = `${STAND_IN_PREFIX}token-`;
const WRITES_COOKIE = "factory-console-stand-in";
const OWNER_LOGIN = "stand-in-owner";

/** What the console sends with a request: the part of fetch's options it uses. */
type StandInRequest = { method?: string; body?: string; headers: Record<string, string> };
/** A change the owner asked of an issue or pull request: its number, the part of GitHub's API it went to, and what it sent. */
type Write = {
  number: number;
  part: "reviews" | "comments" | "labels" | "issue" | "new issue" | "new label";
  body: { event?: string; body?: string; labels?: string[]; state?: string; title?: string; name?: string };
};
// The number of the first issue the owner opens; the stand-in's own end below it.
const FIRST_OPENED = 200;

const productPullRequest = {
  number: 101,
  title: "Export the report as CSV",
  body: "Closes #100\n\nThe report page gains an Export button that downloads the table as a CSV file.",
  url: "https://github.com/stand-in/repository/pull/101",
  headRefOid: "stand-in-head",
  reviews: { nodes: [] },
};

const issue = (number: number, title: string, label: string, body: string, latestComment?: string) => ({
  number,
  title,
  body,
  url: `https://github.com/stand-in/repository/issues/${number}`,
  labels: { nodes: [{ name: label }] },
  comments: { nodes: latestComment ? [{ author: { login: "claude" }, body: latestComment }] : [] },
});

const idea = issue(
  102,
  "Let a person share a report by link",
  "idea",
  "A person shares a report with someone else.",
  "## Should it be built\nYes.\n\n## Building\nA person shares a report by a link that anyone holding it can open.",
);
const flaggedTicket = issue(103, "Retry an export that times out", "needs-human", "An export stops after a minute.", "Answer on this ticket: should an export retry for a minute, or fail at once?");
const retroProposal = issue(
  104,
  "Run the accessibility scan before review",
  "proposal",
  "## Change\nThe accessibility scan runs before the reviewers, so a failing scan costs no review.\n\n## How we will know it works\nA failing scan stops the build before review.",
);

const ACCOUNTS: Record<string, { pullRequests: (typeof productPullRequest)[]; issues: ReturnType<typeof issue>[] }> = {
  owner: { pullRequests: [productPullRequest], issues: [idea, flaggedTicket, retroProposal] },
  "owner-of-three": { pullRequests: [productPullRequest], issues: [idea, flaggedTicket] },
};

const FILES = [
  { filename: "apps/web/src/app/report/page.tsx", status: "modified", patch: "@@ -1 +1 @@\n-<Report />\n+<Report exportable />" },
  {
    filename: "apps/web/e2e/acceptance/100-export-report-csv.spec.ts",
    status: "added",
    patch: '@@ -0,0 +1,2 @@\n+test("AC1: pressing Export downloads the report as CSV", async () => {});\n+test("AC2: an empty report exports its header row alone", async () => {});',
  },
];
const COMMENTS = [{ user: { login: "vercel[bot]" }, updated_at: "2026-01-01T00:00:00Z", body: "[vc]: #stand-in\n| Name | Preview |\n| :--- | :--- |\n| report | [Visit Preview](https://stand-in-preview.vercel.app) |" }];

const HOUR_S = 3_600;
const ago = (seconds: number) => new Date(Date.now() - seconds * 1000).toISOString();

/** Four tickets in progress, each started `seconds` ago, as the console's In progress query reads them. */
function inProgress() {
  const ticket = (number: number, title: string, labels: string[], seconds: number) => ({
    number,
    title,
    url: `https://github.com/stand-in/repository/issues/${number}`,
    labels: { nodes: ["in-progress", ...labels].map((name) => ({ name })) },
    timelineItems: { nodes: [{ createdAt: ago(seconds), label: { name: "in-progress" } }] },
  });
  const pullRequest = (number: number, closes: ReturnType<typeof ticket>, { draft = false } = {}) => ({
    number,
    title: closes.title,
    url: `https://github.com/stand-in/repository/pull/${number}`,
    isDraft: draft,
    headRefName: `feat/${closes.number}-stand-in`,
    author: { login: "claude" },
    labels: { nodes: [] },
    closingIssuesReferences: { nodes: [closes] },
  });
  const tickets = [
    ticket(105, "Let a person print the report", [], 12 * 60),
    ticket(106, "Show the report's total under its table", ["initiative"], 27 * HOUR_S + 5 * 60),
    ticket(108, "Count fix rounds for each agent in the weekly metrics", ["factory"], 3 * HOUR_S + 41 * 60),
    ticket(110, "Research how people share a report today", ["research"], 53 * HOUR_S),
  ];
  const pullRequests = [pullRequest(107, tickets[1]), pullRequest(109, tickets[2]), pullRequest(111, tickets[3], { draft: true })];
  return { viewerPermission: "ADMIN", inProgress: { nodes: tickets }, pullRequests: { nodes: pullRequests } };
}

/** Two tickets merged now, as the factory's record on the `sessions` branch holds them. */
const measures = () =>
  [
    { issue: 112, pr: 113, title: "fix: retry the export when it times out", cost_usd: 9.84, seconds: 10_260, agents: [
      { role: "esme", turns: 112, context_tokens: 184_000, weekly_utilization: 0.6, weekly_utilization_at: ago(2 * HOUR_S) },
      { role: "review", turns: 17, context_tokens: 96_000, weekly_utilization: 0.62, weekly_utilization_at: ago(HOUR_S) },
    ] },
    { issue: 114, pr: 115, title: "feat: name the export file after the report", cost_usd: 1.06, seconds: 560, agents: [{ role: "esme-fix", turns: 18, context_tokens: 150_000 }] },
  ]
    .map((measure) => JSON.stringify({ ...measure, merged_at: ago(0) }))
    .join("\n");

async function readWrites(): Promise<Write[]> {
  const kept = (await cookies()).get(WRITES_COOKIE)?.value;
  return kept ? (JSON.parse(Buffer.from(kept, "base64url").toString()) as Write[]) : [];
}

async function keepWrite(write: Write) {
  const writes = [...(await readWrites()), write];
  // Once the response has begun to stream, Next.js sets no cookie, and the write is not kept (see above).
  (await cookies()).set(WRITES_COOKIE, Buffer.from(JSON.stringify(writes)).toString("base64url"), { httpOnly: true, sameSite: "lax", path: "/" });
}

/** The issues the owner opened, as GitHub numbers them, each with its comments and whether it was closed. */
async function opened() {
  const writes = await readWrites();
  return writes
    .filter((write) => write.part === "new issue")
    .map(({ body }, i) => {
      const number = FIRST_OPENED + i;
      const of = (part: Write["part"]) => writes.filter((write) => write.number === number && write.part === part).map((write) => write.body);
      return {
        number,
        title: body.title ?? "",
        url: `https://github.com/stand-in/repository/issues/${number}`,
        author: { login: OWNER_LOGIN },
        labels: body.labels ?? [],
        closed: of("issue").some(({ state }) => state === "closed"),
        comments: { nodes: of("comments").map((comment) => ({ author: { login: OWNER_LOGIN }, body: comment.body ?? "" })) },
      };
    });
}

/** The account's open pull requests and issues, as the owner's writes left them. */
async function current(account: (typeof ACCOUNTS)[string]) {
  const writes = await readWrites();
  const sent = (number: number, part: Write["part"]) => writes.filter((write) => write.number === number && write.part === part).map((write) => write.body);
  const pullRequests = account.pullRequests.map((pull) => {
    const reviews = sent(pull.number, "reviews").map(({ event }) => ({ author: { login: OWNER_LOGIN }, state: event === "APPROVE" ? "APPROVED" : "CHANGES_REQUESTED", commit: { oid: pull.headRefOid } }));
    return { ...pull, reviews: { nodes: [...pull.reviews.nodes, ...reviews] } };
  });
  const issues = account.issues
    .filter((open) => !sent(open.number, "issue").some(({ state }) => state === "closed"))
    .map((open) => {
      const labels = sent(open.number, "labels").flatMap((body) => (body.labels ?? []).map((name) => ({ name })));
      const comments = sent(open.number, "comments").map(({ body = "" }) => ({ author: { login: OWNER_LOGIN }, body }));
      return { ...open, labels: { nodes: [...open.labels.nodes, ...labels] }, comments: { nodes: [...open.comments.nodes, ...comments] } };
    });
  return { pullRequests, issues };
}

export async function standInGitHub(url: string, init: StandInRequest): Promise<Response> {
  const { pathname } = new URL(url);
  if (pathname === "/login/oauth/access_token") {
    const account = new URLSearchParams(init.body).get("code")?.slice(STAND_IN_PREFIX.length) ?? "";
    return Response.json(account in ACCOUNTS ? { access_token: `${TOKEN_PREFIX}${account}`, token_type: "bearer", expires_in: 28_800 } : { error: "bad_verification_code" });
  }
  const account = ACCOUNTS[init.headers.Authorization.replace(/^Bearer /, "").slice(TOKEN_PREFIX.length)];
  if (!account) return new Response(null, { status: 401 });

  if (pathname === "/graphql" && init.method === "POST" && init.body?.includes("query InProgress")) return Response.json({ data: { repository: inProgress() } });
  if (pathname === "/graphql" && init.method === "POST" && init.body?.includes("query Conversation")) {
    const labelled = (await readWrites()).some((write) => write.part === "new label");
    const conversations = (await opened()).filter((issue) => issue.labels.includes("console") && !issue.closed).reverse();
    return Response.json({ data: { viewer: { login: OWNER_LOGIN }, repository: { viewerPermission: "ADMIN", label: labelled ? { name: "console" } : null, issues: { nodes: conversations } } } });
  }
  if (pathname === "/graphql" && init.method === "POST") {
    const { pullRequests, issues } = await current(account);
    const labelled = (label: string) => ({ nodes: issues.filter((issue) => issue.labels.nodes.some(({ name }) => name === label)) });
    const repository = { viewerPermission: "ADMIN", pullRequests: { nodes: pullRequests }, needsHuman: labelled("needs-human"), proposals: labelled("proposal"), ideas: labelled("idea") };
    return Response.json({ data: { viewer: { login: OWNER_LOGIN }, repository } });
  }
  if (pathname.endsWith("/contents/measures.jsonl")) return new Response(measures());
  if (pathname.endsWith("/SKILL.md")) return new Response(`The ${pathname.split("/").at(-2)} skill.`);
  if (init.method === "POST" && /^\/repos\/[^/]*\/[^/]*\/(issues|labels)$/.test(pathname)) {
    const body = JSON.parse(init.body ?? "{}") as Write["body"];
    if (pathname.endsWith("/labels")) {
      await keepWrite({ number: 0, part: "new label", body });
      return Response.json(body, { status: 201 });
    }
    const number = FIRST_OPENED + (await readWrites()).filter((write) => write.part === "new issue").length;
    await keepWrite({ number, part: "new issue", body });
    return Response.json({ number, title: body.title, html_url: `https://github.com/stand-in/repository/issues/${number}` }, { status: 201 });
  }
  // Adam and Ryan review pull request #109.
  if (pathname.endsWith("/actions/runs")) return Response.json({ workflow_runs: [{ name: "ci", head_branch: "feat/108-stand-in" }] });
  const [, number, part = "issue"] = /^\/repos\/[^/]*\/[^/]*\/(?:pulls|issues)\/(\d+)(?:\/(files|comments|reviews|labels))?$/.exec(pathname) ?? [];
  const held = [...account.pullRequests, ...account.issues, ...(await opened())].some((open) => open.number === Number(number));
  if (!held) return new Response(null, { status: 404 });
  if (init.method === "POST" || init.method === "PATCH") {
    await keepWrite({ number: Number(number), part: part as Write["part"], body: JSON.parse(init.body ?? "{}") as Write["body"] });
    return Response.json({});
  }
  if (Number(number) === productPullRequest.number && (part === "files" || part === "comments")) return Response.json(part === "files" ? FILES : COMMENTS);
  return new Response(null, { status: 404 });
}
