import { askAsAdmin, FACTORY_APP } from "./github";
import { summarise } from "./summary";
import type { ActionKind, Item, ItemKind, NeedsMe } from "./types";

// GitHub's answer to NEEDS_ME, as far as the console reads it. An author is null once their account is deleted.
type Author = { login: string } | null;
type Comment = { author: Author; body: string };
type PullRequest = { number: number; title: string; body: string; url: string; headRefOid: string; reviews: { nodes: { author: Author; state: string; commit: { oid: string } | null }[] } };
type Issue = { number: number; title: string; body: string; url: string; labels: { nodes: { name: string }[] }; comments: { nodes: Comment[] } };
type Issues = { nodes: Issue[] };
type Repository = { viewerPermission: string | null; pullRequests: { nodes: PullRequest[] }; needsHuman: Issues; proposals: Issues; ideas: Issues };
type NeedsMeData = { viewer: { login: string }; repository: Repository | null };

// One request for everything Needs me shows, so a page waits on one answer. An issue list for each
// label, which holds whichever way GitHub combines several labels in one filter. The last 100 comments,
// the most GitHub gives in one page, reach back past what follows an idea's proposal, such as its designs.
const NEEDS_ME = `query NeedsMe($owner: String!, $name: String!) {
  viewer { login }
  repository(owner: $owner, name: $name) {
    viewerPermission
    pullRequests(states: OPEN, labels: ["needs-human"], first: 100) {
      nodes { number title body url headRefOid reviews(last: 100) { nodes { author { login } state commit { oid } } } }
    }
    needsHuman: issues(states: OPEN, labels: ["needs-human"], first: 100) { ...waiting }
    proposals: issues(states: OPEN, labels: ["proposal"], first: 100) { ...waiting }
    ideas: issues(states: OPEN, labels: ["idea"], first: 100) { ...waiting }
  }
}
fragment waiting on IssueConnection {
  nodes { number title body url labels(first: 20) { nodes { name } } comments(last: 100) { nodes { author { login } body } } }
}`;

// The factory's proposal on an idea opens its decision with this heading (.claude/skills/refine).
const PROPOSAL_HEADING = "## Should it be built";
// The factory's comment on an idea for each ticket it files from the proposal (.tinyfactory/scripts/file-slice.sh).
const FILED = "Filed #";

/** What waits for the owner, as `.tinyfactory/scripts/in-progress.sh` reads "waiting for a person". */
export async function readNeedsMe(token: string): Promise<NeedsMe> {
  const answer = await askAsAdmin<NeedsMeData>(token, NEEDS_ME);
  if (answer.status !== "ok") return answer;
  const { data } = answer;
  const owners = data.viewer.login;
  const { needsHuman, proposals, ideas } = data.repository;
  // An issue with two of the labels is in two lists, and is one item.
  const issues = [...needsHuman.nodes, ...proposals.nodes, ...ideas.nodes].filter((issue, i, all) => all.findIndex((other) => other.number === issue.number) === i);
  return {
    status: "ok",
    items: [
      ...data.repository.pullRequests.nodes.filter((pull) => !reviewedByOwner(pull, owners)).map((pull) => item(pull, "pull request", summarise(pull.body))),
      ...issues.flatMap((issue) => {
        const waiting = waitingIssue(issue, owners);
        return waiting ? [item(issue, waiting.kind, waiting.summary)] : [];
      }),
    ],
  };
}

// A review left pending is a draft only its author sees.
const reviewedByOwner = (pull: PullRequest, owner: string) =>
  pull.reviews.nodes.some((review) => review.author?.login === owner && review.state !== "PENDING" && review.commit?.oid === pull.headRefOid);

/** What the owner can do to each type of item from the console, each of which the factory reacts to. */
const ACTIONS: Record<ItemKind, ActionKind[]> = {
  "pull request": ["approve", "request a change"],
  idea: ["approve", "comment"],
  "flagged ticket": ["comment"],
  "retro proposal": ["approve", "reject"],
};

const item = ({ number, title, url }: PullRequest | Issue, kind: ItemKind, summary: string[]): Item => ({ kind, number, title, summary, url, actions: ACTIONS[kind] });

/** The kind of an issue that waits for the owner and what it says to them (.tinyfactory/decisions.md D935a), or `null` when it does not wait. */
function waitingIssue(issue: Issue, owner: string): { kind: ItemKind; summary: string[] } | null {
  const labels = issue.labels.nodes.map((label) => label.name);
  const latest = issue.comments.nodes.at(-1);
  if (labels.includes("needs-human")) {
    return latest?.author?.login === owner ? null : { kind: "flagged ticket", summary: summarise(latest?.body ?? issue.body) };
  }
  if (labels.includes("ready")) return null;
  if (labels.includes("proposal")) return { kind: "retro proposal", summary: summarise(issue.body, "Change") };
  if (!labels.includes("idea")) return null;
  const proposed = issue.comments.nodes.findLastIndex((comment) => comment.body.includes(PROPOSAL_HEADING));
  // The owner answers in a comment, or with the `ready` label, which the factory takes off before it files the tickets.
  const answered = (comment: Comment) => comment.author?.login === owner || (comment.author?.login === FACTORY_APP && comment.body.startsWith(FILED));
  if (proposed === -1 || issue.comments.nodes.slice(proposed).some(answered)) return null;
  return { kind: "idea", summary: summarise(issue.comments.nodes[proposed].body, "Building") };
}
