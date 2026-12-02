import { askAsAdmin, askGitHub, repository } from "./github";
import type { InProgress, PullRequestLink, TicketInProgress } from "./types";

// GitHub's answer to IN_PROGRESS, as far as the console reads it. An author is null once their account is deleted.
type Labels = { nodes: { name: string }[] };
type Ticket = { number: number; title: string; url: string; labels: Labels; timelineItems: { nodes: { createdAt?: string; label?: { name: string } }[] } };
type WorkflowRuns = { workflow_runs: { name: string; head_branch: string | null }[] };
type PullRequest = PullRequestLink & {
  title: string;
  isDraft: boolean;
  headRefName: string;
  author: { login: string } | null;
  labels: Labels;
  closingIssuesReferences: { nodes: Ticket[] };
};
type InProgressData = { repository: { viewerPermission: string | null; inProgress: { nodes: Ticket[] }; pullRequests: { nodes: PullRequest[] } } | null };

// One request for the tickets labelled in-progress and the open pull requests, as in-progress.sh reads both.
const IN_PROGRESS = `query InProgress($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    viewerPermission
    inProgress: issues(states: OPEN, labels: ["in-progress"], first: 100) { nodes { ...ticket } }
    pullRequests(states: OPEN, first: 100) {
      nodes {
        number title url isDraft headRefName author { login } labels(first: 20) { nodes { name } }
        closingIssuesReferences(first: 5) { nodes { ...ticket } }
      }
    }
  }
}
fragment ticket on Issue {
  number title url labels(first: 20) { nodes { name } }
  timelineItems(itemTypes: [LABELED_EVENT], last: 50) { nodes { ... on LabeledEvent { createdAt label { name } } } }
}`;

// Five builds where the variable is unset (.tinyfactory/decisions.md T935a), as in-progress.sh takes.
const DEFAULT_LIMIT = 5;
// How GitHub's GraphQL API names the app that opens the factory's pull requests, which gh writes `app/claude`.
const FACTORY_APP = "claude";
const TICKET_BRANCH = /^[a-z]+\/(\d+)-/;
// The workflow whose run on a pull request ready for review holds Adam's and Ryan's reviews. Its runs are read over REST: the
// console's app may read actions, not checks (.tinyfactory/decisions.md S935c).
const REVIEW_WORKFLOW = "ci";
const RUNS_IN_PROGRESS = "actions/runs?status=in_progress&event=pull_request&per_page=100";

/** The tickets that hold a slot, and the slots the repository variable `IN_PROGRESS_LIMIT` gives. */
export async function readInProgress(token: string): Promise<InProgress> {
  const [answer, limit, runs] = await Promise.all([askAsAdmin<InProgressData>(token, IN_PROGRESS), readLimit(token), askGitHub<WorkflowRuns>(token, `/repos/${repository()}/${RUNS_IN_PROGRESS}`)]);
  if (answer.status !== "ok") return answer;
  const found = answer.data.repository;
  if (limit === null || runs.status !== "ok") return { status: "unreachable" };
  const reviewing = new Set(runs.body.workflow_runs.filter((run) => run.name === REVIEW_WORKFLOW).map((run) => run.head_branch));
  return { status: "ok", limit, tickets: holdingSlots(found.inProgress.nodes, found.pullRequests.nodes, reviewing) };
}

/** The repository variable, or the default where it is unset; `null` when GitHub did not answer. */
async function readLimit(token: string): Promise<number | null> {
  const answer = await askGitHub<{ value: string }>(token, `/repos/${repository()}/actions/variables/IN_PROGRESS_LIMIT`);
  // GitHub answers 404 for a variable that is not set.
  if (answer.status === "refused") return DEFAULT_LIMIT;
  if (answer.status !== "ok") return null;
  if (/^[1-9][0-9]*$/.test(answer.body.value)) return Number(answer.body.value);
  console.error(`The repository variable IN_PROGRESS_LIMIT holds '${answer.body.value}', where in-progress.sh takes a whole number above 0`);
  return DEFAULT_LIMIT;
}

/** What in-progress.sh counts against the limit, by ticket number, then each pull request that names no ticket. */
function holdingSlots(labelled: Ticket[], pullRequests: PullRequest[], reviewing: Set<string | null>): TicketInProgress[] {
  const factory = pullRequests.filter((pull) => pull.author?.login === FACTORY_APP).map((pull) => ({ ...pull, ticket: ticketNumber(pull) }));
  const tickets = new Map<number, Ticket>();
  for (const ticket of [...factory.flatMap((pull) => pull.closingIssuesReferences.nodes), ...labelled]) tickets.set(ticket.number, ticket);
  const isLabelled = (number: number) => labelled.some((ticket) => ticket.number === number);
  const numbers = [...new Set([...labelled.map((ticket) => ticket.number), ...factory.flatMap((pull) => (pull.ticket === null ? [] : [pull.ticket]))])].sort((a, b) => a - b);

  const held = numbers.flatMap((number): TicketInProgress[] => {
    const its = factory.filter((pull) => pull.ticket === number);
    const forReview = its.filter((pull) => !pull.isDraft);
    const ticket = tickets.get(number);
    // Every pull request ready for review waits for a person: the ticket is in Needs me.
    if (forReview.length > 0 && forReview.every(waitsForPerson)) return [];
    // A draft an interrupted build left, whose ticket waits with `ready` for a slot to free.
    if (forReview.length === 0 && its.length > 0 && !isLabelled(number) && ticket && hasLabel(ticket, "ready")) return [];
    const shown = forReview[0] ?? its[0];
    return [
      {
        number,
        title: ticket?.title ?? shown.title,
        url: ticket?.url ?? shown.url,
        agent: forReview.some((pull) => reviewing.has(pull.headRefName)) ? "Adam and Ryan" : builder(ticket),
        pullRequest: shown ? link(shown) : null,
        seconds: ticket ? inProgressFor(ticket) : null,
      },
    ];
  });
  const unnamed = factory
    .filter((pull) => pull.ticket === null && (pull.isDraft || !waitsForPerson(pull)))
    .map((pull) => ({ number: null, title: pull.title, url: pull.url, agent: null, pullRequest: link(pull), seconds: null }));
  return [...held, ...unnamed];
}

const ticketNumber = (pull: PullRequest) => {
  const match = TICKET_BRANCH.exec(pull.headRefName);
  return match ? Number(match[1]) : null;
};
const hasLabel = (labelled: { labels: Labels }, name: string) => labelled.labels.nodes.some((label) => label.name === name);
const waitsForPerson = (pull: PullRequest) => hasLabel(pull, "needs-human");
const link = ({ number, url }: PullRequestLink): PullRequestLink => ({ number, url });

/** Who builds a ticket of its type, as implement.yml chooses the engineer. */
function builder(ticket: Ticket | undefined): string {
  if (ticket && hasLabel(ticket, "factory")) return "Fred";
  if (ticket && hasLabel(ticket, "research")) return "Rosa";
  return "Esme";
}

/** Seconds since the ticket last got `in-progress`, or `null` when GitHub lists no such event. */
function inProgressFor(ticket: Ticket): number | null {
  const since = ticket.timelineItems.nodes.filter((event) => event.label?.name === "in-progress").at(-1)?.createdAt;
  return since ? Math.floor((Date.now() - Date.parse(since)) / 1000) : null;
}
