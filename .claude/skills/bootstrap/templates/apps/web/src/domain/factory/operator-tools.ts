import type Anthropic from "@anthropic-ai/sdk";
import { z } from "zod";

import { CONVERSATION_LABEL } from "./conversation";
import { readCostAndTime } from "./cost";
import { askGitHub, type GitHubAnswer, repository } from "./github";
import { readInProgress } from "./in-progress";
import { readNeedsMe } from "./needs-me";

/** What a tool did, for the model and for the owner. */
export type ToolResult = { content: string; summary: string; failed: boolean };

type Tool = { description: string; input: z.ZodObject; run: (token: string, input: never, trust: Trust) => Promise<ToolResult> };
type Author = { login: string } | null;
type RestIssue = { number: number; title: string; body: string | null; state: string; html_url: string; user: Author; author_association: string; labels: { name: string }[]; pull_request?: object };
type RestComment = { user: Author; author_association: string; created_at: string; body: string | null };
type RestReview = { user: Author; author_association: string; state: string; body: string | null };
type RestPull = { number: number; title: string; draft: boolean; html_url: string; user: Author; author_association: string; head: { ref: string }; labels: { name: string }[] };
type RestRun = { id: number; name: string; status: string; conclusion: string | null; head_branch: string | null; event: string; html_url: string; created_at: string; head_repository: { full_name: string } | null };

// The factory's own two bots, by the full login GitHub's REST API gives, which no person's username can be (trusted.sh).
const BOTS = new Set(["github-actions[bot]", "claude[bot]"]);
const LOGIN = /^[A-Za-z0-9][A-Za-z0-9_-]*$/;
const LABEL = z.string().regex(/^[A-Za-z0-9_-]+$/, "a label of the factory's");
const NUMBER = z.number().int().positive();
// A file's text past this is left out, so one large file does not fill the context every later request rereads.
const FILE_CHARACTERS = 100_000;
const TYPES = ["initiative", "bug", "tweak", "chore", "research", "factory"] as const;

/**
 * Whether the factory may act on what an account wrote, as `.tinyfactory/scripts/trusted.sh` decides: one of the two bots,
 * or an account that may write to the repository. GitHub is asked once for each account in a reply.
 */
export class Trust {
  private known = new Map<string, Promise<boolean>>();

  constructor(private token: string) {}

  async of(author: Author, association: string): Promise<boolean> {
    const login = author?.login ?? "";
    if (BOTS.has(login) || association === "OWNER") return true;
    if (!LOGIN.test(login)) return false;
    if (!this.known.has(login)) this.known.set(login, this.ask(login));
    return (await this.known.get(login)) ?? false;
  }

  async keep<Written extends { user: Author; author_association: string }>(written: Written[]): Promise<Written[]> {
    const trusted = await Promise.all(written.map((one) => this.of(one.user, one.author_association)));
    return written.filter((_, i) => trusted[i]);
  }

  private async ask(login: string): Promise<boolean> {
    const answer = await askGitHub<{ permission: string }>(this.token, `/repos/${repository()}/collaborators/${login}/permission`);
    // An account GitHub would not say anything about is left out, as a stranger is.
    return answer.status === "ok" && ["admin", "maintain", "write"].includes(answer.body.permission);
  }
}

const read = (summary: string, body: unknown): ToolResult => ({ content: JSON.stringify(body), summary, failed: false });
const failed = (summary: string, answer: GitHubAnswer<unknown>): ToolResult => ({
  content: answer.status === "refused" ? `GitHub refused the request with HTTP ${answer.statusCode}.` : `GitHub could not be reached (${answer.status}).`,
  summary,
  failed: true,
});
const refused = (summary: string, why: string): ToolResult => ({ content: why, summary, failed: true });
const labels = (issue: { labels: { name: string }[] }) => issue.labels.map((label) => label.name);

/** Answers a refusal when issue `number` is a conversation, which no tool changes, and `null` when it may be changed. */
async function conversationGuard(token: string, number: number, summary: string): Promise<ToolResult | null> {
  const issue = await askGitHub<RestIssue>(token, `/repos/${repository()}/issues/${number}`);
  if (issue.status !== "ok") return failed(summary, issue);
  return labels(issue.body).includes(CONVERSATION_LABEL) ? refused(summary, `#${number} is a conversation with the operator, which no tool changes.`) : null;
}

const TOOLS = {
  list_open_issues: {
    description: "Lists the open tickets, with a label when one is given: number, title and labels. Pull requests and conversations are left out.",
    input: z.object({ label: LABEL.optional().describe("Only the tickets with this label, such as ready or needs-human") }),
    run: async (token: string, { label }: { label?: string }, trust: Trust) => {
      const summary = label ? `Read the open tickets labelled ${label}` : "Read the open tickets";
      const answer = await askGitHub<RestIssue[]>(token, `/repos/${repository()}/issues?state=open&per_page=100${label ? `&labels=${label}` : ""}`);
      if (answer.status !== "ok") return failed(summary, answer);
      const tickets = answer.body.filter((issue) => !issue.pull_request && !labels(issue).includes(CONVERSATION_LABEL));
      return read(summary, (await trust.keep(tickets)).map((issue) => ({ number: issue.number, title: issue.title, labels: labels(issue) })));
    },
  },
  list_pull_requests: {
    description: "Lists the open pull requests: number, title, whether a draft, branch and labels.",
    input: z.object({}),
    run: async (token: string, _: object, trust: Trust) => {
      const summary = "Read the open pull requests";
      const answer = await askGitHub<RestPull[]>(token, `/repos/${repository()}/pulls?state=open&per_page=100`);
      if (answer.status !== "ok") return failed(summary, answer);
      const pulls = await trust.keep(answer.body);
      return read(summary, pulls.map((pull) => ({ number: pull.number, title: pull.title, draft: pull.draft, branch: pull.head.ref, labels: labels(pull), url: pull.html_url })));
    },
  },
  read_thread: {
    description: "Reads a ticket or pull request: its title, description, state, labels, comments and, for a pull request, reviews.",
    input: z.object({ number: NUMBER }),
    run: async (token: string, { number }: { number: number }, trust: Trust) => {
      const summary = `Read #${number}`;
      const path = `/repos/${repository()}/issues/${number}`;
      const [issue, comments] = await Promise.all([askGitHub<RestIssue>(token, path), askGitHub<RestComment[]>(token, `${path}/comments?per_page=100`)]);
      if (issue.status !== "ok") return failed(summary, issue);
      if (comments.status !== "ok") return failed(summary, comments);
      const reviews = issue.body.pull_request ? await askGitHub<RestReview[]>(token, `/repos/${repository()}/pulls/${number}/reviews?per_page=100`) : null;
      if (reviews && reviews.status !== "ok") return failed(summary, reviews);
      const opened = issue.body;
      const openerTrusted = await trust.of(opened.user, opened.author_association);
      const keptComments = await trust.keep(comments.body);
      const keptReviews = reviews?.status === "ok" ? await trust.keep(reviews.body.filter((review) => review.state !== "PENDING")) : [];
      return read(summary, {
        number,
        kind: opened.pull_request ? "pull request" : "ticket",
        state: opened.state,
        labels: labels(opened),
        url: opened.html_url,
        // Withheld, as thread.sh withholds them: an account with no write access wrote them.
        ...(openerTrusted ? { title: opened.title, body: opened.body ?? "" } : { withheld: "The title and description, by an account with no write access." }),
        comments: keptComments.map((comment) => ({ author: comment.user?.login, at: comment.created_at, body: comment.body ?? "" })),
        reviews: keptReviews.map((review) => ({ author: review.user?.login, state: review.state, body: review.body ?? "" })),
        left_out: comments.body.length - keptComments.length + (reviews?.status === "ok" ? reviews.body.length : 0) - keptReviews.length,
      });
    },
  },
  list_runs: {
    description: "Lists the latest workflow runs, on a branch when one is given: id, workflow, status, conclusion, branch, event, start and link.",
    input: z.object({ branch: z.string().regex(/^[A-Za-z0-9._/-]+$/).optional() }),
    run: async (token: string, { branch }: { branch?: string }) => {
      const summary = branch ? `Read the runs on ${branch}` : "Read the latest runs";
      const answer = await askGitHub<{ workflow_runs: RestRun[] }>(token, `/repos/${repository()}/actions/runs?per_page=30${branch ? `&branch=${encodeURIComponent(branch)}` : ""}`);
      if (answer.status !== "ok") return failed(summary, answer);
      // A fork's run carries a stranger's branch name, and is left out (.tinyfactory/decisions.md A654a).
      const ours = answer.body.workflow_runs.filter((run) => run.head_repository?.full_name === repository());
      return read(
        summary,
        ours.map((run) => ({ id: run.id, workflow: run.name, status: run.status, conclusion: run.conclusion, branch: run.head_branch, event: run.event, started: run.created_at, url: run.html_url })),
      );
    },
  },
  read_file: {
    description: "Reads a file of the repository, on main or on the branch given.",
    input: z.object({
      path: z.string().regex(/^(?!\/)(?!.*(^|\/)\.\.(\/|$))[^\s?#]+$/, "a path inside the repository"),
      branch: z.string().regex(/^[A-Za-z0-9._/-]+$/).optional(),
    }),
    run: async (token: string, { path, branch }: { path: string; branch?: string }) => {
      const summary = `Read ${path}${branch ? ` on ${branch}` : ""}`;
      const answer = await askGitHub<string>(token, `/repos/${repository()}/contents/${path.split("/").map(encodeURIComponent).join("/")}${branch ? `?ref=${encodeURIComponent(branch)}` : ""}`, { raw: true });
      if (answer.status !== "ok") return failed(summary, answer);
      const text = answer.body.length > FILE_CHARACTERS ? `${answer.body.slice(0, FILE_CHARACTERS)}\n[The rest of the file, ${answer.body.length - FILE_CHARACTERS} characters, is left out.]` : answer.body;
      return { content: text, summary, failed: false };
    },
  },
  read_needs_me: {
    description: "Reads what waits for the owner, as the console's Needs me shows it: pull requests, ideas, flagged tickets and retro proposals.",
    input: z.object({}),
    run: async (token: string) => {
      const answer = await readNeedsMe(token);
      return answer.status === "ok" ? read("Read what needs you", answer.items) : refused("Read what needs you", `GitHub could not be read (${answer.status}).`);
    },
  },
  read_in_progress: {
    description: "Reads the tickets that hold a slot, and how many slots there are, as the console's In progress shows them.",
    input: z.object({}),
    run: async (token: string) => {
      const answer = await readInProgress(token);
      return answer.status === "ok" ? read("Read what is in progress", answer) : refused("Read what is in progress", `GitHub could not be read (${answer.status}).`);
    },
  },
  read_costs: {
    description: "Reads today's cost and time from the factory's record: each ticket merged today with its cost, each agent's sessions, and the week's spend.",
    input: z.object({}),
    run: async (token: string) => {
      const answer = await readCostAndTime(token);
      return answer.status === "ok" ? read("Read the cost and time", answer) : refused("Read the cost and time", `GitHub could not be read (${answer.status}).`);
    },
  },
  file_ticket: {
    description: "Files a ticket of one type, written to its template as the ticket skill says. It is not started until it gets the ready label.",
    input: z.object({ type: z.enum(TYPES), title: z.string().min(1).max(60), body: z.string().min(1) }),
    run: async (token: string, { type, title, body }: { type: string; title: string; body: string }) => {
      const answer = await askGitHub<RestIssue>(token, `/repos/${repository()}/issues`, { method: "POST", body: JSON.stringify({ title, body, labels: [type] }) });
      if (answer.status !== "ok") return failed(`Could not file "${title}"`, answer);
      return read(`Filed #${answer.body.number}: ${title}`, { number: answer.body.number, url: answer.body.html_url });
    },
  },
  comment: {
    description: "Comments on a ticket or pull request, in the owner's name.",
    input: z.object({ number: NUMBER, body: z.string().min(1) }),
    run: async (token: string, { number, body }: { number: number; body: string }) => {
      const summary = `Commented on #${number}`;
      // The owner's comment that holds it would start the claude workflow as well.
      if (body.includes("@claude")) return refused(summary, "A comment may not hold @claude: the claude workflow would answer it too.");
      const guard = await conversationGuard(token, number, summary);
      if (guard) return guard;
      const answer = await askGitHub(token, `/repos/${repository()}/issues/${number}/comments`, { method: "POST", body: JSON.stringify({ body }) });
      return answer.status === "ok" ? read(summary, { done: true }) : failed(summary, answer);
    },
  },
  add_label: {
    description: "Adds a label to a ticket or pull request in the owner's name. The ready label starts the ticket's build, as the owner's own click does.",
    input: z.object({ number: NUMBER, label: LABEL }),
    run: async (token: string, { number, label }: { number: number; label: string }) => {
      const summary = `Added ${label} to #${number}`;
      if (label === CONVERSATION_LABEL) return refused(summary, `The ${CONVERSATION_LABEL} label marks a conversation, and no tool adds it.`);
      const guard = await conversationGuard(token, number, summary);
      if (guard) return guard;
      // As Approve does on an idea or a retro proposal in the console.
      const answer = await askGitHub(token, `/repos/${repository()}/issues/${number}/labels`, { method: "POST", body: JSON.stringify({ labels: [label] }) });
      return answer.status === "ok" ? read(summary, { done: true }) : failed(summary, answer);
    },
  },
  remove_label: {
    description: "Removes a label from a ticket or pull request in the owner's name.",
    input: z.object({ number: NUMBER, label: LABEL }),
    run: async (token: string, { number, label }: { number: number; label: string }) => {
      const summary = `Removed ${label} from #${number}`;
      if (label === CONVERSATION_LABEL) return refused(summary, `The ${CONVERSATION_LABEL} label marks a conversation, and no tool removes it.`);
      const guard = await conversationGuard(token, number, summary);
      if (guard) return guard;
      const answer = await askGitHub(token, `/repos/${repository()}/issues/${number}/labels/${label}`, { method: "DELETE" });
      return answer.status === "ok" ? read(summary, { done: true }) : failed(summary, answer);
    },
  },
} satisfies Record<string, Tool>;

type ToolName = keyof typeof TOOLS;

/** The tools, by name, as the API takes them. Their order and text never change, so the prompt's cached prefix holds. */
export const TOOL_DEFINITIONS: Anthropic.Beta.BetaTool[] = (Object.keys(TOOLS) as ToolName[]).sort().map((name) => ({
  name,
  description: TOOLS[name].description,
  input_schema: z.toJSONSchema(TOOLS[name].input) as Anthropic.Beta.BetaTool.InputSchema,
  // Each input streams as it is written; it is checked against its schema below before the tool runs.
  eager_input_streaming: true,
}));

/** Runs tool `name` with the owner's token on an input the model wrote, which is checked first. */
export async function runTool(token: string, name: string, input: unknown, trust: Trust): Promise<ToolResult> {
  if (!(name in TOOLS)) return refused(`Asked for a tool that does not exist: ${name}`, `There is no tool named ${name}.`);
  const tool: Tool = TOOLS[name as ToolName];
  const parsed = tool.input.safeParse(input);
  if (!parsed.success) return refused(`Wrote an input ${name} does not take`, JSON.stringify({ INVALID_JSON: JSON.stringify(input), problems: parsed.error.issues }));
  return tool.run(token, parsed.data as never, trust);
}
