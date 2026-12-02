/** What can wait for the owner on Needs me. */
export type ItemKind = "pull request" | "idea" | "flagged ticket" | "retro proposal";

/** What the owner can do to an item from the console, each GitHub's own: a review, a comment, the `ready` label or closing it. */
export type ActionKind = "approve" | "request a change" | "comment" | "reject";

export type Action = { kind: "approve" | "reject" } | { kind: "request a change" | "comment"; text: string };

/** Something on GitHub that waits for the owner. `summary` is its paragraphs to the owner, as plain text; `actions`, what its type takes. */
export type Item = { kind: ItemKind; number: number; title: string; summary: string[]; url: string; actions: ActionKind[] };

/** What the console answers before it reads anything else: the owner is not signed in, is not the repository's admin, or GitHub did not answer. */
export type Refusal = { status: "signed out" } | { status: "not found" } | { status: "unreachable" };

export type NeedsMe = Refusal | { status: "ok"; items: Item[] };

/** The `AC<n>:` titles of one file a pull request adds under `apps/web/e2e/acceptance/`. */
export type AcceptanceTests = { path: string; titles: string[] };

/** What a pull request that changes `apps/` gives the owner to check: the address of its Vercel deployment, when GitHub records one, and its acceptance tests. */
export type ProductChange = { preview: string | null; acceptanceTests: AcceptanceTests[] };

/** An item and, for a product pull request, what it changes in the product. */
export type ItemDetail = Item & { product: ProductChange | null };

/** An item that waits, with the count of everything that waits. */
export type ItemAnswer = Refusal | { status: "ok"; item: ItemDetail; waiting: number };

/** What became of an action: GitHub did it; GitHub or the console refused it; or the console answered before asking, as for a read. */
export type ActionAnswer = Refusal | { status: "done" } | { status: "refused" };

/** A pull request on GitHub, by its number and address. */
export type PullRequestLink = { number: number; url: string };

/**
 * Work that holds one of the slots for builds, as `.tinyfactory/scripts/in-progress.sh` lists it: a ticket, or a pull request of
 * the factory's that names none, whose `number` is `null`. `agent` is the one whose workflow runs on it now, or who builds its
 * type; `seconds`, how long it has been in progress since it got `in-progress`.
 */
export type TicketInProgress = { number: number | null; title: string; url: string; agent: string | null; pullRequest: PullRequestLink | null; seconds: number | null };

/** What is in progress, with the number of slots `IN_PROGRESS_LIMIT` gives. */
export type InProgress = Refusal | { status: "ok"; limit: number; tickets: TicketInProgress[] };

/** A ticket merged today: what its sessions cost, and how long it took from its build's start to its merge. */
export type MergedTicket = { number: number; title: string; url: string; costUsd: number; seconds: number | null };

/** An agent's sessions on the tickets merged today, and the most tokens one of its requests read. */
export type AgentDay = { agent: string; sessions: number; turns: number; contextTokens: number | null };

/** What the tickets merged since Monday cost, and the share of the plan's weekly limit the latest session recorded, if any did. */
export type WeekUsage = { spentUsd: number; utilization: number | null };

/** Today's cost and time, UTC, from the factory's record on the `sessions` branch. */
export type CostAndTime = Refusal | { status: "ok"; spentUsd: number; merged: MergedTicket[]; agents: AgentDay[]; week: WeekUsage };

/** A message of a conversation with the operator: the owner's, or the operator's answer with what it did and why it stopped short, if it did. */
export type ConversationMessage = { from: "owner" | "operator"; text: string; actions: string[]; error: string | null };

/** The owner's open conversation with the operator, by its issue's number and address, or none: `number` is `null`. */
export type Conversation = Refusal | { status: "ok"; number: number | null; url: string | null; messages: ConversationMessage[] };

/** What the panel shows while the operator answers: the answer as it is written, each thing it does, and why it stopped short. */
export type OperatorEvent = { type: "text"; text: string } | { type: "action"; text: string } | { type: "error"; text: string };

/** The operator answering a message, or why it does not: the console refuses an empty message. */
export type MessageAnswer = Refusal | { status: "refused" } | { status: "answering"; events: ReadableStream<OperatorEvent> };

