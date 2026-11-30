# Factory decisions

- One row per decision that `CLAUDE.md` says to record, and nothing else: no paragraph, list or note. This file holds only the sections; `factory/scripts/decisions.sh <this file>` prints the whole record.
- **File:** a ticket's rows go in `decisions/<ticket>.md` beside this file (`setup.md` for a Source of `setup`), as tables with a section's columns and no heading. A pull request adds its own file and edits no shared one.
- **ID:** the section's letter and the number of the ticket adding the row (`T62`), with a letter after it when the ticket adds several to one section (`A69a`, `A69b`); never renumbered or reused. Rows numbered in order (`T4`) came first and keep their IDs. Everything cites a decision by its ID.
- **Decision:** what is true now, in one present-tense sentence of 25 words or fewer. **Why:** the evidence or event that forced the choice, in 30 words or fewer.
- **Tradeoffs:** what the choice costs and what it gains, technically and for users or the business, in 40 words or fewer; never empty.
- **Rejected:** an alternative that was really tried, measured or weighed, and what happened, in 30 words or fewer; empty when there was none.
- **Source:** the tickets that hold the story (`#47`), or `setup`. A row that adds a check links here to the failure the check prevents: the ticket or pull request where it happened. The row alone gives the reason; a row over a limit is several decisions, so split it.
- A changed decision is rewritten in the file it lives in and keeps its ID; its old choice goes in Rejected. "To revisit" rows (Idea, Parked because, Revisit when) take 25, 30 and 30 words. A file written in five columns, before Rejected, keeps them until it is rewritten whole.

## T: Tickets and state

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## A: Agents

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## M: Merging and deploying

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## P: Pull requests

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## W: Workflow changes

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## S: Stack and setup

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## U: Setup changes after a merge

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## D: Design

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## H: Housekeeping

| ID | Decision | Why | Tradeoffs | Rejected | Source |
|---|---|---|---|---|---|

## R: To revisit

| ID | Idea | Parked because | Revisit when | Source |
|---|---|---|---|---|
