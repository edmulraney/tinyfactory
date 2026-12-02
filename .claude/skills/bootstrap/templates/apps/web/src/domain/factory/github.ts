import { outboundFetch } from "@/lib/outbound";

import { STAND_IN_PREFIX, standInGitHub } from "./stand-in";
import type { Refusal } from "./types";

const API = "https://api.github.com";
const TOKEN_URL = "https://github.com/login/oauth/access_token";
// How GitHub's GraphQL API names the app the factory writes as, which gh writes `app/claude`.
export const FACTORY_APP = "claude";
export const AUTHORIZE_URL = "https://github.com/login/oauth/authorize";

/** What GitHub answered, or why it gave nothing to read: it refused the request, with the HTTP status code it gave, or did not answer it. */
export type GitHubAnswer<Body> = { status: "ok"; body: Body } | { status: "signed out" } | { status: "refused"; statusCode: number } | { status: "unreachable" };
/** `raw` asks for a file's contents as GitHub holds them, answered as text. */
export type GitHubRequest = { method?: "GET" | "POST" | "PATCH" | "DELETE"; body?: string; raw?: boolean };
export type GrantedToken = { token: string; expiresInS: number | undefined };
type TokenAnswer = { access_token?: string; expires_in?: number; error?: string };

// A code or token of the stand-in goes to the stand-in, and never in production (ARCHITECTURE.md, "Factory console").
const standIn = (credential: string) => process.env.VERCEL_ENV !== "production" && credential.startsWith(STAND_IN_PREFIX);

/** The repository the console reads: the one this deployment was built from. */
export function repository(): string {
  return `${process.env.VERCEL_GIT_REPO_OWNER ?? ""}/${process.env.VERCEL_GIT_REPO_SLUG ?? ""}`;
}

/** Asks GitHub's API at `path` in the owner's name. */
export async function askGitHub<Body>(token: string, path: string, { method = "GET", body, raw = false }: GitHubRequest = {}): Promise<GitHubAnswer<Body>> {
  const url = `${API}${path}`;
  const init = { method, body, headers: { Authorization: `Bearer ${token}`, Accept: raw ? "application/vnd.github.raw+json" : "application/vnd.github+json" } };
  try {
    const response = standIn(token) ? await standInGitHub(url, init) : await outboundFetch(url, init);
    // GitHub answers 401 to a token it no longer takes: the sign-in expired or was revoked.
    if (response.status === 401) return { status: "signed out" };
    if (response.ok) return { status: "ok", body: (raw ? await response.text() : await response.json()) as Body };
    console.error(`GitHub answered ${response.status} to ${method} ${path}`);
    if (response.status < 500) return { status: "refused", statusCode: response.status };
  } catch (cause) {
    console.error(`GitHub did not answer ${method} ${path}`, cause);
  }
  return { status: "unreachable" };
}

type AdminData = { repository: { viewerPermission: string | null } | null };
type AdminAnswer<Data extends AdminData> = { status: "ok"; data: Data & { repository: NonNullable<Data["repository"]> } } | Refusal;

/** What GitHub's GraphQL API answers to `query`, which takes the repository as `$owner` and `$name`, or why the console shows none of it. */
export async function askAsAdmin<Data extends AdminData>(token: string, query: string): Promise<AdminAnswer<Data>> {
  const [owner, name] = repository().split("/");
  const answer = await askGitHub<{ data?: Data }>(token, "/graphql", { method: "POST", body: JSON.stringify({ query, variables: { owner, name } }) });
  // A read GitHub refuses is one the page cannot show, as one it never answered.
  if (answer.status === "refused") return { status: "unreachable" };
  if (answer.status !== "ok") return answer;
  const { data } = answer.body;
  if (!data) {
    console.error("GitHub answered the console's query with no data", answer.body);
    return { status: "unreachable" };
  }
  // To any account but the repository's admin, the console does not exist.
  if (data.repository?.viewerPermission !== "ADMIN") return { status: "not found" };
  return { status: "ok", data: data as Data & { repository: NonNullable<Data["repository"]> } };
}

/** The owner's token for the code GitHub returned them with, or `null` when GitHub grants none. */
export async function exchangeCode(code: string): Promise<GrantedToken | null> {
  const form = new URLSearchParams({ client_id: process.env.CONSOLE_GITHUB_CLIENT_ID ?? "", client_secret: process.env.CONSOLE_GITHUB_CLIENT_SECRET ?? "", code });
  const init = { method: "POST", body: form.toString(), headers: { Accept: "application/json", "Content-Type": "application/x-www-form-urlencoded" } };
  try {
    const response = standIn(code) ? await standInGitHub(TOKEN_URL, init) : await outboundFetch(TOKEN_URL, init);
    const answer = (await response.json()) as TokenAnswer;
    if (answer.access_token) return { token: answer.access_token, expiresInS: answer.expires_in };
    console.error("GitHub granted no token for the code it returned", answer.error ?? response.status);
  } catch (cause) {
    console.error("GitHub did not answer the exchange of a sign-in code", cause);
  }
  return null;
}
