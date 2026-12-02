# What the bootstrap still can't do

The bootstrap skill (`.claude/skills/bootstrap/`) records what is automated: each script says what it does, and `scaffold.sh` builds a project in an empty folder. This file lists the rest: steps not yet automated, steps only a human can do, and each provider's gotchas.

## Not automated yet

| Step | State | What it would take |
|---|---|---|
| One-day previews | One browser step | Vercel's project API rejects the retention setting. `database.sh` opens the page, prints the four values, and confirms them on its next run. One-day retention keeps preview database branches under Neon's limit (`free-tier.md` [entry 1](free-tier/entry-1.md)) |
| Locking `main` on a private free-plan repo | GitHub rejects rulesets and branch protection there. The factory's guards replace them: a git hook in agent jobs and the `guard-main` alarm | GitHub Pro, or a public repo; `github.sh` sets the ruleset by itself when GitHub allows it. That path has never run: no setup has met a repo where GitHub allows the ruleset |
| The board's automations | One browser step | GitHub has no API to switch a project's automations on. When `FACTORY_BOARD_TEMPLATE_OWNER` and `FACTORY_BOARD_TEMPLATE_NUMBER` name a template board, `board.sh` creates the new board as a copy of it and prints the click for the one automation a copy lacks. With no template it builds the board from nothing. It leaves an existing board as it is. On any board it opens the page, prints the clicks for each of the five automations that is off, and confirms them on its next run. For "Auto-add to project" it prints the repository and the filter to enter, `is:issue is:open -label:console`: every ticket, and no pull request or conversation of the factory console, because a card is a ticket. The API cannot read the filter, so a board whose filter lacks `-label:console` takes each conversation as a card. The API says only whether each automation is on, not which column it sets, so the column is not checked. What a copy carries is under Gotchas, Git and GitHub |
| Letting the workflow installer through a ruleset on `main` | `workflow-app.sh` puts the project's workflow app on the bypass list of the ruleset `github.sh` sets. It was written against GitHub's documentation and a stub | The first setup run on a public repo or a paid plan tests it, because GitHub allows the ruleset only there. No setup has met such a repo |
| Trusting the app's address in Neon Auth | `sign-in.sh` adds production's address to the trusted domains of production's branch. It was written against Neon's API specification and a stub | The first setup run with the owner's logins on a project whose list lacks the address tests it |
| Publishing the package to npm | A person's step: `pnpm release <version>` runs `.tinyfactory/scripts/release.sh` | `npm publish` cannot be undone and needs the owner's npm login, which the factory does not store. The script prints the release's notes and waits for the owner's y before it tags the version, creates its GitHub release and publishes. `npx tinyfactory <name>` (`bin/tinyfactory.mjs`) runs the package of that name on npm, and `npx github:<owner>/tinyfactory <name>` runs the same command from the repository |
| Signed in to the console when setup ends | `deploy.sh` opens production's `/factory/sign-in`. It was written against GitHub's documentation and a stub | The first setup run tests it: one Authorize click lands the owner signed in on `/factory`. GitHub's documentation does not say whether a later sign-in, by an owner who authorised the app before, asks again: a second run of setup, which opens the sign-in again, shows it |
| Bootstrap run end to end in one go | Each script is tested; the whole sequence has never run on a brand-new repo | Delete everything and run it for a fresh project |
| Setting a passphrase-free signing key | Preflight detects the hang but does not fix it | `git config --local user.signingkey` in `github.sh`, choosing a key loaded in ssh-agent |

## Setup changes that wait for a session

When a merged pull request changes a setup script, `.tinyfactory/scripts/apply-setup.sh` runs it if the factory holds a credential for it: `board.sh` (the `BOARD_TOKEN` secret) and `labels.sh` (the workflow's own token). If the script fails, its output goes on the ticket, the ticket gets `needs-human` and the run fails. `apply-setup.sh` cannot run the scripts in this table, because the factory stores no Vercel credential and no credential with admin rights on the repo (decisions [M9](decisions/setup.md), [U2](decisions/36.md)). For each, it says so on the pull request and adds `needs-human`, and the change takes effect when the script next runs in a session with the owner's logins.

| Script | Needs |
|---|---|
| `vercel.sh` | The owner's Vercel login |
| `database.sh` | The owner's Vercel login |
| `github.sh` (repo settings, the ruleset on `main`) | Admin rights on the repo |
| `preview-access.sh` | The owner's Vercel login, and admin rights on the repo to store the secret |
| `database-key.sh` | The owner's Vercel login, a Neon sign-in approved in the browser, and admin rights on the repo to store the secret |
| `sign-in.sh` | The owner's Vercel login, a Neon sign-in approved in the browser, a GitHub login that reads the repo's variables, and admin rights on the repo to push the account module to `main` |
| `agent-token.sh`, `board-token.sh`, `workflow-app.sh` | A browser approval by the owner, and admin rights on the repo to store the secret |
| `console-app.sh` | A browser approval by the owner, and the owner's Vercel login to store the app's client secret |

## Human-only (technical limits)

A script starts each of these steps and waits while the human approves in a browser, or at the terminal for Neon's terms. The human types a command only to agree to Neon's terms when an agent runs setup.

| Step | Why |
|---|---|
| The purpose interview and choosing the mission | Only the human knows what they are building. The `purpose` skill runs it; `purpose.sh` opens that skill from a terminal |
| GitHub login with `repo`, `workflow`, `project` | OAuth consent. `project` is account-wide and cannot be narrowed to one repo |
| Vercel login | OAuth consent |
| Claude subscription token | OAuth consent; `agent-token.sh` starts it and stores the token |
| Board token | A one-time code approved in the browser; `board-token.sh` starts it and stores the token, which has the `project` scope only |
| The workflow app | Two clicks in the browser: GitHub creates an app only from its owner's browser, and no API installs one. `workflow-app.sh` opens both pages, waits, and stores the key |
| The console app | The same two clicks; `console-app.sh` opens both pages, waits, and gives production on Vercel the app's client ID and client secret. Installing an app does not authorise it, so the owner also clicks Authorize on the sign-in that `deploy.sh` opens at the end (decisions [S939b](decisions/939.md)) |
| The operator's Claude API key | Only the owner can make a key in the Claude Console and choose what pays for it. No setup script asks for it: the owner sets `ANTHROPIC_API_KEY` on Vercel for Production, as the owner guide says, and redeploys. Until then production shows no operator ([S938a](decisions/938.md)) |
| Installing GitHub Apps (Claude, Vercel) | No API creates an installation. It is done once per account: with "All repositories" chosen, later projects need nothing |
| Neon sign-in | OAuth consent in the browser; `database-key.sh` starts it with Neon's CLI and waits, and `sign-in.sh` uses the same session. It works for a Neon account that Vercel created. The session stays on the owner's machine; only a key limited to this project is stored in GitHub |
| Neon terms | Only the person who is bound by Neon's marketplace terms can agree to them. `database.sh` prints the links and asks at the terminal before it accepts them through the Vercel CLI. With no terminal, as when an agent runs setup, it stops and prints the command for the human to run in one |

## Agent jobs on the owner's runner

`pnpm runner` runs the agent jobs on the owner's own machine, so only the owner can start it. [`runner/README.md`](runner/README.md) says what it needs and does.

## Gotchas

**Vercel**
- The Hobby plan does not deploy a private repo owned by a GitHub organization. A personal private repo works, including commits the Claude app authored and pushed.
- Importing the repo before its first push makes the first build fail. A monorepo needs Root Directory `apps/web`.
- Vercel skips an empty commit as "didn't affect this project". It also skips one that changes only `.tinyfactory/`, `.claude/` or `.github/`, which are workspace packages for that reason. Every other branch push gets a preview. A change to a file outside every workspace package (the root's documents, `product/`) counts as a change to everything and is built. A skipped commit's status is still `success`, and Vercel's PR comment then holds no preview URL; CI tests the preview the branch was last tested on, unless the last deployment before it failed.
- Previews sit behind a Vercel login (HTTP 302). CI needs the bypass secret from `preview-access.sh`.
- Vercel creates no GitHub deployment records here; CI reads the preview URL from Vercel's PR comment after its commit status goes green.
- `vercel api` exists in CLI 65.x but not 50.x; scripts call `npx vercel@latest`.
- `vercel link` drops a `.env.local` with a short-lived token; `database.sh` removes it. With `--yes --project <name>` it creates a project for a name it does not find. `vercel env pull --project <name>` links nothing, and fails on such a name (CLI 68.0.0).
- Vercel tries to build every branch, including `sessions`, and fails on the missing app folder. An "ignored build step" does not help: the root directory check fails first. `sessions-branch.sh`, which every script that writes the branch sources, keeps an `apps/web/vercel.json` on it with `git.deploymentEnabled: false`.
- A preview's Neon database branch is deleted only when the last Vercel deployment for its git branch is deleted, and Vercel keeps previews 30 days. Neon's free plan allows 10 branches. So previews are kept one day, set in the dashboard because the project API rejects `deploymentExpiration`. On a busy day one day was still too long, so CI also deletes the database branch itself through Neon (`free-tier.md` [entry #672](free-tier/672.md)).
- On 14 November 2026 the factory stalled on Neon's branch limit after twelve pull requests in a day. A fix round could not help, because Vercel skips its empty commit and rebuilds no preview. Deleting the stale database branches and redeploying the failed preview cleared it.
- Vercel's CLI login cannot create a token ("Cannot create tokens for this app"). Vercel rejected a dashboard token's request for a token limited to one project (HTTP 403), and a Vercel token's request for another token of any kind ("You don't have permission to create the token"). The factory stores no Vercel token (decisions [M9](decisions/setup.md)).
- Vercel's CLI rejects deletions when no person is at the terminal: `vercel remove` answers with a command to run "only after a human approves", and `vercel api -X DELETE` needs an explicit skip flag.
- The per-preview database branch setting is not in Vercel's CLI or API spec, and the connection record shows no field for it until it has been switched on once. Comparing the record before and after ticking the box by hand found `deployments`, which the connection endpoint accepts in a PATCH.
- Vercel creates the Neon database but gives the project no Neon API key, and has no command or API for database branches. Neon's own CLI login (`npx neonctl auth`) works for an account created through Vercel and can create a key limited to one project; Neon's documentation says it does not, and that the CLI needs an API key there. The Neon project id is the database resource's external id in Vercel, and a preview's branch is named `preview/<git branch>`.
- A deployment that got its own database branch shows `integrations: {status: "ready"}` in its record; one that did not shows `null`.
- In the connection dialog, the "Create Database Branch For Deployment" boxes stay greyed out until "Require Active Resource Before Deploy" is switched on.

**Neon Auth**
- `sign-in.sh` has switched Neon Auth on, through Neon's CLI, for a database Vercel created. Vercel's own form offers it when the database is created, and `database.sh` answers `auth=false`. Neon's documentation excludes only projects with IP Allow or Private Networking. If Neon rejects the request, `sign-in.sh` prints the clicks and confirms them on its next run.
- Neon's integration gives each preview the auth address of its own database branch. With auth on for the production branch, Neon provisions it on each `preview/…` branch and gives that preview's deployment its own `NEON_AUTH_BASE_URL` when it builds, as it does `DATABASE_URL`. Such per-branch values are never listed in the project's settings. So `sign-in.sh` sets the address for production only.
- Seen, though not documented: when auth is switched on after the database was made, Neon's integration lists `NEON_AUTH_BASE_URL` itself, in one record for production, previews and development. `sign-in.sh` says which it found, and leaves a listed one alone; a project's `dev-branch.mts` reads the one for development as the sign that production's branch has Neon Auth.
- How people sign in is two settings of a database branch: Magic Link, off until switched on (`PATCH …/branches/{id}/auth/plugins/magic-link`), and email and password, on until switched off (`PATCH …/auth/email_and_password`); `GET …/auth/plugins` shows both. `sign-in.sh` switches the link on and the password off for the production branch and every `preview/…` branch that has Neon Auth (decisions [S342a](decisions/342.md)). A preview's branch made before auth was on has none: `neon neon-auth status` says so, and the script passes over it. Neon's CLI has no command that changes Magic Link, so the script sends all three requests with the CLI's `api` command (neonctl 9.6.3).
- Neon Auth answers `INVALID_ORIGIN` to a sign-in or a new account from an address that is not among the branch's trusted domains, and the list starts empty. `GET …/branches/{id}/auth/domains` shows it, and `POST` there with `domain` and `auth_provider` adds one. `sign-in.sh` adds production's address, the repo variable `PRODUCTION_URL`, to production's branch, and no pattern.
- A step of `ci.yml`'s `checks` job switches Magic Link on, with the Neon key, for production's branch and for the preview's branch of the pull request it checks, so a preview made before the link was on can send one with no session on the owner's machine. It leaves email and password as they are, because switching them off locks people out of an app that still signs them in by password; `sign-in.sh` switches them off, run once the app on `main` sends a link. A failure shows in that step's log and fails no check; for a product with no accounts Neon has no sign-in settings to show, so the step is expected to fail in every run. If it fails for a product with accounts, `sign-in.sh` in a session with the owner's logins does the same.
- A branch made from production copies its users. `ci.yml`'s `e2e` job deletes them before the end-to-end tests run, so no account kept in production can sign in on a preview. A draft runs no job, and Vercel still builds its preview with a database branch, so a draft's preview keeps production's people until the pull request is marked ready (#660). Sessions do not carry over: a cookie belongs to one domain.
- The CLI's `neon-auth enable` answers a branch that already has auth (HTTP 409) with what is there, so it is safe to repeat; `neon-auth status` prints a sentence, not JSON, for a branch with none.
- The cookie secret must be at least 32 characters; `openssl rand -base64 32` gives 44.

**Claude in Actions**
- The Claude app only issues a token when the workflow file on `main` is identical to the one running. From a PR that adds or edits the workflow, the action skips itself and still reports success.
- `claude-code-action` rejects the `push` trigger.
- A failed agent run shows only `is_error: true`. Run the `agent-check` workflow to see the API error.
- `claude setup-token` hard-wraps the token at terminal width; a hand-copied token was truncated to 79 characters and failed with a 401.
- PRs opened by the Claude app need `allowed_bots: claude` on any Claude step they trigger.
- Claude's own progress comments fire `issue_comment`; the job's `if` must skip them.
- `claude-fable-5-2` needs CLI 2.1.290+. An older local CLI cannot run it; Actions installs the latest.

**Git and GitHub**
- `commit.gpgsign` with a passphrase-protected key makes `git commit` hang at an invisible prompt.
- With two `gh` accounts on one machine, every script acts as the active one; check it before setup. `gh auth refresh` has no `-u` flag.
- Without squash-only merging, the first merge made a merge commit; `github.sh` sets squash-only merging.
- When two jobs pushed to the `sessions` branch at once, the rebase in a clone with no committer identity silently saved nothing. `sessions-branch.sh` retries from a fresh clone and verifies the push, for every script that writes the branch.
- A workflow's own token cannot touch a personal project board, and a token with only `project` cannot see a private repo's issues ("Could not resolve to a node"). So no workflow moves a card: GitHub's own project automations add and move them. The `project`-only token is kept for the one thing it can do, re-running `board.sh`, which is why that script skips the repo link when its login cannot see the repo.
- Setting a board's columns without passing each existing column's `id` replaces them: cards lose their status and every automation that pointed at a column is reset. `board.sh` passes the ids.
- A copied board (seen on 17 November 2026, ticket #283) carries the Status columns, the four views and these automations switched on, each still setting its column: "Item added to project", "Pull request linked to issue", "Item closed", "Item reopened". A card added to the copy was in Backlog, closed in Deployed, reopened in Backlog. It does not carry "Auto-add to project", which is not listed on the copy at all: it names the repository, so that click stays.
- GitHub fills the filter of "Auto-add to project" with `is:issue,pr is:open label:bug` (seen on 19 November 2026). Left as it is, the board takes only tickets labelled `bug`, and pull requests as cards of their own.
- The template board is private, by the owner's choice, so only the owner's account can copy it. For any other account `board.sh` builds the board from nothing and prints all five clicks. That path was written against a stub: what GitHub answers an account that cannot see the template is assumed to be "Could not resolve", as it is for a repo.
- No card has an assignee: the agents all act as one GitHub App, which cannot be assigned.
- GitHub's project automations cannot react to a label. A column only a label could fill stays empty; use a filtered view.
- A step that holds a secret must not run scripts from a pull request's checkout, or after pull request code or an agent has run in the same job: the pull request can change the script.
- Anything a workflow does with its own token (merging, labelling, opening issues) starts no other workflow, except `gh workflow run`. That is why any `guard-main` run means a bot pushed to `main`, and why `merge-group.sh` starts the retro and the workflow installer that way, and `merge-queue.sh` the run that tests and merges.
- A workflow's own token can never write a file in `.github/workflows/`, whatever permissions the job asks for; neither can the Claude app. So the project has its own app, which only `install-workflows.yml` uses.
- A workflow file must be on `main` before `gh workflow run` can start it, and a pull request that changes a file in `.github/workflows/` runs its changed version at once. So the sources live in `.tinyfactory/workflows/`, where GitHub runs nothing.

**Scaffold**
- shadcn's `init` (4.23) rewrites `globals.css` with `--font-sans: var(--font-sans)`, which points at itself; `scaffold.sh` repoints it at the layout's font variable. It also makes dark mode class-based, so the app no longer follows the system setting.
- shadcn installs a package called `cn`. It is shadcn's own (repo `shadcn-ui/cn`), not a typo-squat of the `cn` helper.
- shadcn's own components use one-off values, so the lint rule against them is off for `src/components/ui`.
- Removing Tailwind's palette also removes `black` and `white`; the theme adds them back.
- shadcn's stock destructive button and badge (red text on a pale red tint) fail WCAG AA with a contrast ratio of 3.82:1, where AA asks for 4.5:1. The accessibility scan catches it the first time one appears on a page.
- create-next-app fails if the parent folder is missing, pins `@types/node` to 20 (Vitest needs 22+), and needs `next typegen` before `tsc` on a clean checkout.
- `$(pnpm -v)` inside `cat > package.json <<EOF` returns nothing, because the redirect has already created an empty `package.json`.
- `apps/web/AGENTS.md` is generated by create-next-app and re-created by `next dev`. Commit it.

## Fallback: labels instead of a board

An owner who will not grant the account-wide `project` scope skips `board.sh` and `board-token.sh`. Ticket state is then labels (`ready`, `in-progress`, `needs-human`, `deployed`, and `proposal` and `proof` for what the board shows in views of their own), which need nothing extra and live inside the repo. The factory reads the board for one thing, the order of the waiting tickets: with no board, the ticket that has waited longest with `ready` starts first.
