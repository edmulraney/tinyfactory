import { askAsAdmin, askGitHub, type GitHubAnswer, repository } from "./github";
import type { ConversationMessage, Refusal } from "./types";

/**
 * A conversation with the operator is an issue with this label, which no workflow and no script of the factory takes
 * for a ticket. The owner's messages and the operator's replies are its comments, each made with the owner's token.
 */
export const CONVERSATION_LABEL = "console";

/** The figures the API gave for the requests of one reply, and what the operator did in it, as its comment keeps them. */
export type ReplyRecord = {
  models: string[];
  requests: number;
  input_tokens: number;
  output_tokens: number;
  cache_read_input_tokens: number;
  cache_creation_input_tokens: number;
  context_tokens: number;
  actions: { tool: string; input: unknown; summary: string; failed: boolean }[];
  error: string | null;
};

/** An open conversation: its issue, and its messages oldest first. */
export type OpenConversation = { number: number; url: string; messages: ConversationMessage[] };

/** The owner's latest open conversation, or `null`, and whether the repository has the label yet. */
export type ConversationRead = Refusal | { status: "ok"; labelled: boolean; conversation: OpenConversation | null };

type Comment = { author: { login: string } | null; body: string };
type Issue = { number: number; url: string; author: { login: string } | null; comments: { nodes: Comment[] } };
type ConversationData = {
  viewer: { login: string };
  repository: { viewerPermission: string | null; label: { name: string } | null; issues: { nodes: Issue[] } } | null;
};

// The last 100 comments are 50 exchanges, more than a conversation that is worth its cost holds.
const CONVERSATION = `query Conversation($owner: String!, $name: String!) {
  viewer { login }
  repository(owner: $owner, name: $name) {
    viewerPermission
    label(name: "${CONVERSATION_LABEL}") { name }
    issues(states: OPEN, labels: ["${CONVERSATION_LABEL}"], first: 20, orderBy: { field: CREATED_AT, direction: DESC }) {
      nodes { number url author { login } comments(last: 100) { nodes { author { login } body } } }
    }
  }
}`;

// Each comment the console makes opens with one of these, so a reader tells a message from a reply. The reply's
// record is JSON whose < and > are escaped, so it never closes the HTML comment early.
const MARKER = /^<!-- console: (message|reply)(?: (\{.*?\}))? -->\n\n?/;

export const messageBody = (text: string) => `<!-- console: message -->\n\n${text}`;

export const replyBody = (text: string, record: ReplyRecord) =>
  `<!-- console: reply ${JSON.stringify(record).replace(/</g, "\\u003c").replace(/>/g, "\\u003e")} -->\n\n${text}`;

/** The owner's latest open conversation. Only the owner's own comments are read: anyone else's is left out. */
export async function readConversation(token: string): Promise<ConversationRead> {
  const answer = await askAsAdmin<ConversationData>(token, CONVERSATION);
  if (answer.status !== "ok") return answer;
  const owner = answer.data.viewer.login;
  const { label, issues } = answer.data.repository;
  // Only someone who may write can label an issue, and the console opens a conversation as its owner.
  const open = issues.nodes.find((issue) => issue.author?.login === owner);
  const conversation = open && {
    number: open.number,
    url: open.url,
    messages: open.comments.nodes.filter((comment) => comment.author?.login === owner).map((comment) => message(comment.body)),
  };
  return { status: "ok", labelled: label !== null, conversation: conversation ?? null };
}

function message(body: string): ConversationMessage {
  const [marker, kind, record] = MARKER.exec(body) ?? [];
  const text = body.slice(marker?.length ?? 0);
  if (kind !== "reply") return { from: "owner", text, actions: [], error: null };
  const kept = JSON.parse(record ?? "{}") as Partial<ReplyRecord>;
  return { from: "operator", text, actions: (kept.actions ?? []).map((action) => action.summary), error: kept.error ?? null };
}

/** Opens a conversation as an issue of the owner's, making its label first where the repository lacks it. */
export async function openConversation(token: string, labelled: boolean): Promise<GitHubAnswer<OpenConversation>> {
  if (!labelled) {
    const made = await askGitHub(token, `/repos/${repository()}/labels`, {
      method: "POST",
      body: JSON.stringify({ name: CONVERSATION_LABEL, color: "EDEDED", description: "A conversation with the operator in the factory console; no ticket" }),
    });
    // 422: another request made it first.
    if (made.status !== "ok" && !(made.status === "refused" && made.statusCode === 422)) return made;
  }
  const opened = await askGitHub<{ number: number; html_url: string }>(token, `/repos/${repository()}/issues`, {
    method: "POST",
    // The body names no ticket by number, so measures.sh never counts the conversation as a ticket opened from one.
    body: JSON.stringify({ title: "Conversation with the operator", body: "Messages from the factory console.", labels: [CONVERSATION_LABEL] }),
  });
  if (opened.status !== "ok") return opened;
  return { status: "ok", body: { number: opened.body.number, url: opened.body.html_url, messages: [] } };
}
