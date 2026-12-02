---
name: bootstrap
description: Set up a new factory project end to end (monorepo, purpose, GitHub repo, hosting, database, board, agents). Use when starting a project in an empty directory, or to repair a partly set-up one.
---

# Bootstrap

Ask the human nothing about setup: they only answer the purpose interview, agree to Neon's terms, and approve in a browser when a script waits for it.

## Steps

From the project root, `scripts/bootstrap.sh` runs every step in order. Each is a script in `scripts/` that is safe to re-run; run them one at a time to handle a failure or an approval in between: `preflight.sh`, `scaffold.sh`, `purpose.sh`, `github.sh`, `vercel.sh`, `database.sh`, `database-key.sh`, `sign-in.sh`, `preview-access.sh`, `board.sh`, `board-token.sh`, `workflow-app.sh`, `console-app.sh`, `agent-token.sh`, `deploy.sh`.

Run a script that waits for the human in the background, and pass on the code, URL or clicks it prints word for word. Never hand the human a command to type, except the one `database.sh` prints.

- `preflight.sh` fails: run each listed `fix:` command yourself (a login command prints a one-time code and a URL, then waits), and re-run preflight when it exits.
- `purpose.sh` skips when you run the bootstrap yourself: run the `purpose` skill in the conversation at that point, so the first commit carries the purpose.
- `database.sh` stops before it creates the database when you run it: only the human may agree to Neon's terms. Pass on the links and the command it prints, and re-run it once they have run that command in a terminal.
- `database.sh` and `board.sh` end by printing clicks for what no API can set: pass them on, then re-run the script to confirm.
- `database-key.sh` may open a Neon sign-in: the human signs in the way the Vercel account does.
- `sign-in.sh` skips a product whose `PURPOSE.md` says it has no accounts. If Neon fails to switch sign-in on, it prints clicks: pass them on, then re-run it.
- `board-token.sh` waits up to 15 minutes: the human approves as the account that owns the repo.
- `workflow-app.sh` and `console-app.sh`: the human clicks **Create GitHub App**, then installs it on **only this repo**; 10 minutes each.
- `agent-token.sh` waits up to 10 minutes for a browser approval.
- `deploy.sh` opens the console: pass on its address.
- The Claude GitHub App must be installed on the account, by the human: `https://github.com/apps/claude`.

## What belongs where

- **`manifest.txt`** lists the files the factory owns, each by its place in a project; `scaffold.sh` copies them into new projects, those under `apps/` from `templates/` where this repo holds no app, and makes `.github/workflows/` from `.tinyfactory/workflows/`.
- **`templates/`** holds the seeds each project edits afterwards (`CLAUDE.md`, `ARCHITECTURE.md`, `GLOSSARY.md`, `DESIGN.md`, `TASTE.md`, the health service the factory's route calls, and the app's first code: the database folder, the `usage` module and the waitlist, `ARCHITECTURE.md`'s reference feature). `sign-in.sh` alone copies `templates/accounts/`. `PURPOSE.md` is not a seed.
- Any change to the factory after setup is a `factory` ticket. `.tinyfactory/scripts/apply-setup.sh` applies a merged change to one of these scripts where the factory holds a credential that can; `.tinyfactory/manual-steps.md` lists the scripts that wait for a session.
- A decision row that `CLAUDE.md` calls for goes in the ticket's file in `.tinyfactory/decisions/`, in the same commit, as the header of `.tinyfactory/decisions.md` says. A service setting changed for cost or quota gets an entry in the ticket's file in `.tinyfactory/free-tier/`, as `.tinyfactory/free-tier.md` says.
- Anything done by hand during setup is a bug in the bootstrap: put it in a script or the manifest, and re-run `scaffold.sh` in an empty directory to check.

## When a script fails

- Fix the cause, then the script, so the next run needs no help.
- `scaffold.sh` installs the latest Next.js, so a change in a generator is the likeliest cause of a failure: read `apps/web/AGENTS.md` and the docs it points to before changing generated code.
- An agent run in Actions fails with no clear error: run the `agent-check` workflow, which prints the API error.
- `vercel.sh` reports the repo is not accessible: give the human `https://github.com/apps/vercel/installations/new` to install Vercel's GitHub App, then re-run the script.
- A workflow change takes effect once merged and installed (`install-workflows.yml`), never from a pull request.
