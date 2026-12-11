# The factory's delivery numbers by week

`.tinyfactory/scripts/metrics.sh` writes this page from what GitHub and git hold. A week is an ISO week that has ended, UTC, and holds the pull requests merged in it. The first four measures are those of DORA. The last five are means over the pull requests whose measures `measures.jsonl` recorded at their merge.

## Merges a day

The pull requests merged into `main` in the week, divided by its seven days.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Merges a day" 0 --> 15.6
  bar [1.9, 1.4, 15.6]
```

| Week | Merges a day | Counted over |
|---|---|---|
| 2026-W47 | 1.9 | 13 merges |
| 2026-W48 | 1.4 | 10 merges |
| 2026-W49 | 15.6 | 109 merges |

## Time from `ready` to deployed

The mean time from the first `ready` label on a ticket to the `deployed` label its merge led to. A ticket that deployed nothing is left out.

No week holds this measure yet.

## Merges followed by a bug ticket or a revert

The share of the merges of the week that a later ticket labelled `bug` names, by the number of the pull request or of its ticket, or that a later pull request reverted.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Percent of merges" 0 --> 1
  bar [0, 0, 0]
```

| Week | Percent of merges | Counted over |
|---|---|---|
| 2026-W47 | 0 | 0 of 13 merges |
| 2026-W48 | 0 | 0 of 10 merges |
| 2026-W49 | 0 | 0 of 109 merges |

## Rework

The share of the lines added by the pull requests of product tickets merged in the week that the pull requests merged after each, ten at most, changed or deleted (`.tinyfactory/scripts/quality.sh`).

```mermaid
xychart-beta
  x-axis ["2026-W47"]
  y-axis "Percent of added lines" 0 --> 25
  bar [25]
```

| Week | Percent of added lines | Counted over |
|---|---|---|
| 2026-W47 | 25 | 1 of 4 added lines |

## Fix rounds for each pull request

The mean number of fix rounds, those the owner asked for included.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Fix rounds" 0 --> 0.38
  bar [0, 0, 0.38]
```

| Week | Fix rounds | Counted over |
|---|---|---|
| 2026-W47 | 0 | 12 recorded pull requests |
| 2026-W48 | 0 | 10 recorded pull requests |
| 2026-W49 | 0.38 | 109 recorded pull requests |

## Agent sessions for each pull request

The mean number of agent sessions whose transcript gave a cost.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Sessions" 0 --> 4.8
  bar [2.9, 4.8, 4.7]
```

| Week | Sessions | Counted over |
|---|---|---|
| 2026-W47 | 2.9 | 12 recorded pull requests |
| 2026-W48 | 4.8 | 10 recorded pull requests |
| 2026-W49 | 4.7 | 109 recorded pull requests |

## Turns for each pull request

The mean number of turns the agents took, over every transcript kept for the pull request and its ticket.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Turns" 0 --> 108
  bar [81, 90, 108]
```

| Week | Turns | Counted over |
|---|---|---|
| 2026-W47 | 81 | 12 recorded pull requests |
| 2026-W48 | 90 | 10 recorded pull requests |
| 2026-W49 | 108 | 109 recorded pull requests |

## Actions minutes for each pull request

The mean number of Actions minutes billed for the runs of the pull request and its ticket.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Minutes" 0 --> 66.6
  bar [34.3, 29.2, 66.6]
```

| Week | Minutes | Counted over |
|---|---|---|
| 2026-W47 | 34.3 | 12 recorded pull requests |
| 2026-W48 | 29.2 | 10 recorded pull requests |
| 2026-W49 | 66.6 | 109 recorded pull requests |

## Claude cost for each pull request

The mean Claude usage at API prices.

```mermaid
xychart-beta
  x-axis ["2026-W47", "2026-W48", "2026-W49"]
  y-axis "Dollars" 0 --> 4.61
  bar [3.26, 2.36, 4.61]
```

| Week | Dollars | Counted over |
|---|---|---|
| 2026-W47 | 3.26 | 12 recorded pull requests |
| 2026-W48 | 2.36 | 10 recorded pull requests |
| 2026-W49 | 4.61 | 109 recorded pull requests |
