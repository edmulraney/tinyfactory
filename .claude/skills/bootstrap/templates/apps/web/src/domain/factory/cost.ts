import { askAsAdmin, askGitHub, repository } from "./github";
import type { AgentDay, CostAndTime, MergedTicket } from "./types";

// A line of `measures.jsonl`, as far as the console reads it: one merged ticket, written by .tinyfactory/scripts/ticket-cost.sh.
// A line written before a field was recorded lacks it.
type Session = { role: string; turns: number | null; context_tokens?: number | null; weekly_utilization?: number | null; weekly_utilization_at?: string | null };
type Measure = { issue: number; title: string; merged_at: string; cost_usd: number; seconds: number | null; agents?: Session[] };
type PermissionData = { repository: { viewerPermission: string | null } | null };

const DAY_MS = 24 * 60 * 60 * 1000;
const PERMISSION = `query Permission($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { viewerPermission } }`;
// The factory's record of each merged ticket, on the branch that holds its sessions.
const MEASURES = "contents/measures.jsonl?ref=sessions";
// A session's role is its agent's name, but for the one session in which Adam and Ryan review together.
const AGENT_OF_ROLE: Record<string, string> = { review: "Adam and Ryan" };
// A pull request's title is its ticket's title after the commit type (CLAUDE.md, "Commits, branches and PR titles").
const COMMIT_TYPE = /^[a-z]+: /;

/** Today's cost and time, and this week's usage, both by the UTC day the record counts in; a week starts on Monday. */
export async function readCostAndTime(token: string): Promise<CostAndTime> {
  const [permission, measures] = await Promise.all([askAsAdmin<PermissionData>(token, PERMISSION), askGitHub<string>(token, `/repos/${repository()}/${MEASURES}`, { raw: true })]);
  if (permission.status !== "ok") return permission;
  // A repository with no merged ticket yet has no record, nor the branch that holds it.
  if (measures.status === "refused" && measures.statusCode !== 404) return { status: "unreachable" };
  if (measures.status === "signed out" || measures.status === "unreachable") return measures;

  const record = (measures.status === "ok" ? measures.body : "")
    .split("\n")
    .filter((line) => line.trim())
    .map((line) => JSON.parse(line) as Measure);
  const today = Math.floor(Date.now() / DAY_MS) * DAY_MS;
  // 1 January 1970 was a Thursday: Monday is four days on from the start of each seven since.
  const monday = Math.floor((Date.now() - 4 * DAY_MS) / (7 * DAY_MS)) * 7 * DAY_MS + 4 * DAY_MS;
  const since = (start: number) => record.filter((measure) => Date.parse(measure.merged_at) >= start);
  const merged = since(today);
  const week = since(monday);

  return {
    status: "ok",
    spentUsd: total(merged),
    merged: merged.map(mergedTicket).sort((a, b) => b.costUsd - a.costUsd),
    agents: agentsOf(merged),
    week: { spentUsd: total(week), utilization: latestUtilization(week) },
  };
}

const total = (measures: Measure[]) => measures.reduce((sum, measure) => sum + measure.cost_usd, 0);

const mergedTicket = ({ issue, title, cost_usd, seconds }: Measure): MergedTicket => {
  const summary = title.replace(COMMIT_TYPE, "");
  return { number: issue, title: summary.charAt(0).toUpperCase() + summary.slice(1), url: `https://github.com/${repository()}/issues/${issue}`, costUsd: cost_usd, seconds };
};

/** Each agent's sessions on the tickets, most turns first. */
function agentsOf(measures: Measure[]): AgentDay[] {
  const agents = new Map<string, AgentDay>();
  for (const session of measures.flatMap((measure) => measure.agents ?? [])) {
    // A fix round's role names its engineer, as `esme-fix`.
    const role = session.role.split("-")[0];
    const agent = AGENT_OF_ROLE[role] ?? role.charAt(0).toUpperCase() + role.slice(1);
    const day = agents.get(agent) ?? { agent, sessions: 0, turns: 0, contextTokens: null };
    const context = session.context_tokens ?? null;
    agents.set(agent, {
      agent,
      sessions: day.sessions + 1,
      turns: day.turns + (session.turns ?? 0),
      contextTokens: context === null ? day.contextTokens : Math.max(day.contextTokens ?? 0, context),
    });
  }
  return [...agents.values()].sort((a, b) => b.turns - a.turns);
}

/** The share of the plan's weekly limit the latest of the sessions recorded, or `null` when none did. */
function latestUtilization(measures: Measure[]): number | null {
  let latest: { utilization: number; at: number } | null = null;
  for (const { weekly_utilization: utilization, weekly_utilization_at: at } of measures.flatMap((measure) => measure.agents ?? [])) {
    if (utilization == null || !at) continue;
    if (!latest || Date.parse(at) > latest.at) latest = { utilization, at: Date.parse(at) };
  }
  return latest?.utilization ?? null;
}
