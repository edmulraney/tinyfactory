import { askGitHub, type GitHubAnswer, repository } from "./github";
import type { AcceptanceTests, ProductChange } from "./types";

type ChangedFile = { filename: string; status: string; patch?: string };
type IssueComment = { user: { login: string } | null; updated_at: string; body: string | null };

const ACCEPTANCE_TEST = /^apps\/web\/e2e\/acceptance\/.+\.spec\.ts$/;
// A test's title, in any of the quotes a string takes.
const TITLE = /(["'`])(AC\d+:.*?)\1/g;
// As .tinyfactory/scripts/wait-for-preview.sh reads it: the app's own comment, which a person cannot write as (.tinyfactory/decisions.md U563l).
const VERCEL = "vercel[bot]";
const PREVIEW = /https:\/\/[a-z0-9-]+\.vercel\.app/;

/** What pull request `number` changes in the product, or `null` when it changes nothing in `apps/`. */
export async function readProductChange(token: string, number: number): Promise<GitHubAnswer<ProductChange | null>> {
  const [files, comments] = await Promise.all([
    askGitHub<ChangedFile[]>(token, `/repos/${repository()}/pulls/${number}/files?per_page=100`),
    askGitHub<IssueComment[]>(token, `/repos/${repository()}/issues/${number}/comments?per_page=100`),
  ]);
  if (files.status !== "ok") return files;
  if (comments.status !== "ok") return comments;
  if (!files.body.some((file) => file.filename.startsWith("apps/"))) return { status: "ok", body: null };

  const acceptanceTests = files.body.filter((file) => file.status === "added" && ACCEPTANCE_TEST.test(file.filename)).map(titlesOf);
  // The comment Vercel edited last holds the newest preview; a newer comment may only say a deployment was skipped.
  const vercel = comments.body
    .filter((comment) => comment.user?.login === VERCEL)
    .reduce<IssueComment | undefined>((last, comment) => (last && last.updated_at >= comment.updated_at ? last : comment), undefined);
  return { status: "ok", body: { preview: vercel?.body?.match(PREVIEW)?.[0] ?? null, acceptanceTests } };
}

// An added file's patch holds every line of it, each after a "+".
function titlesOf({ filename, patch = "" }: ChangedFile): AcceptanceTests {
  const added = patch
    .split("\n")
    .filter((line) => line.startsWith("+"))
    .map((line) => line.slice(1))
    .join("\n");
  return { path: filename, titles: [...added.matchAll(TITLE)].map((match) => match[2]) };
}
