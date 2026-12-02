import { askGitHub, type GitHubRequest, repository } from "./github";
import { readNeedsMe } from "./needs-me";
import { readToken } from "./session";
import type { Action, ActionAnswer, Item } from "./types";

// What arrives was posted to a server action, so it may be anything.
function isAction(action: unknown): action is Action {
  if (typeof action !== "object" || action === null) return false;
  const { kind, text } = action as Record<string, unknown>;
  if (kind === "approve" || kind === "reject") return true;
  return (kind === "request a change" || kind === "comment") && typeof text === "string" && text.trim() !== "";
}

/** GitHub's own request for `action` on `item`: a review on a pull request; a label, a comment or closing on an issue. */
function request({ kind, number }: Item, action: Action): [string, GitHubRequest] {
  const issue = `/repos/${repository()}/issues/${number}`;
  const post = (path: string, body: object): [string, GitHubRequest] => [path, { method: "POST", body: JSON.stringify(body) }];
  switch (action.kind) {
    case "approve":
      return kind === "pull request" ? post(`/repos/${repository()}/pulls/${number}/reviews`, { event: "APPROVE" }) : post(`${issue}/labels`, { labels: ["ready"] });
    case "request a change":
      return post(`/repos/${repository()}/pulls/${number}/reviews`, { event: "REQUEST_CHANGES", body: action.text });
    case "comment":
      return post(`${issue}/comments`, { body: action.text });
    case "reject":
      return [issue, { method: "PATCH", body: JSON.stringify({ state: "closed", state_reason: "not_planned" }) }];
  }
}

/** Does `action` on GitHub, in the owner's name, to item `number` while it waits for them and its type takes the action. */
export async function actOnItem(number: unknown, action: unknown): Promise<ActionAnswer> {
  const token = await readToken();
  if (!token) return { status: "signed out" };
  const needsMe = await readNeedsMe(token);
  if (needsMe.status !== "ok") return needsMe;
  const item = needsMe.items.find((waiting) => waiting.number === number);
  if (!isAction(action)) return { status: "refused" };
  // An item whose type changed since the page read it no longer waits for this action.
  if (!item?.actions.includes(action.kind)) return { status: "not found" };
  const answer = await askGitHub(token, ...request(item, action));
  if (answer.status === "refused") return { status: "refused" };
  return answer.status === "ok" ? { status: "done" } : answer;
}
