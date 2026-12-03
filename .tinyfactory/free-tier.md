# Staying on the free tier

Each entry in the log is a setting or design choice made to stretch a free limit, or a change to a workflow's jobs, with the numbers that justify it and whether setup applies it by itself.

**Add an entry whenever a setting changes for cost or quota.** Say what was set, which limit it protects, the before and after in units someone can check, and why it could or could not be automated. A new entry goes in its ticket's own file, `free-tier/<ticket>.md` beside this file, so two pull requests never edit the same file. It is headed `### #<ticket>. <title>` (`#62a`, `#62b` when one ticket adds several), ends with its one `- **Automated:**` line, and is cited as `entry #62`. The first entries are numbered in order (`entry 8`), each in `free-tier/entry-<n>.md`. They keep their numbers, and no new numbered entry is added.

**This file holds only how an entry is written, and the headings of the log's sections.** A file in `free-tier/` that starts with a section's heading holds that section; every entry is printed under Log. `.tinyfactory/scripts/free-tier.sh` prints the whole log, and `.tinyfactory/scripts/check-free-tier.sh` checks its shape in `pnpm lint`.

**A change that adds a recurring draw on a free plan's allowance** (a schedule, a job on every run) names in its entry the event-driven alternative, and says why that alternative will not do.

**A change to a workflow's jobs** gives in its entry, for each kind of run it touches, the minutes a private repository is billed before and after, each job rounded up to a whole minute: `- **Numbers, Actions minutes:** a push that changes no factory file: 1 before, 4 after.` A kind of run that bills more is a defect unless the ticket names the increase. `check-free-tier.sh` fails a change to a workflow's `on:`, or that adds a job or changes a job's `if:` or `strategy:`, when no entry it adds gives both numbers.

## The limits

## Log

## When to start paying
