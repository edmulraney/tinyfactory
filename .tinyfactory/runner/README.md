# Agent jobs on the owner's runner

Four jobs that run an agent (`implement`, `fix`, `retro`, `review`) run on GitHub's hosted runner, billed by the minute in a private repo, unless the repository variable `AGENT_RUNNER` names the label of a self-hosted runner, which GitHub bills nothing (`free-tier.md` [entry #426](../free-tier/426.md)). `pnpm runner`, which is `.tinyfactory/scripts/runner.sh`, runs those jobs on the owner's machine until it is stopped (decisions [A744a](../decisions/744.md)). Checks and tests stay on GitHub's runner. `.tinyfactory/scripts/minutes.sh <day> <day>` shows what the four jobs were billed on a day.

## What `pnpm runner` needs

- Docker running;
- a `gh` login that administers the repository;
- a private repository. In a public one a stranger's pull request could name the runner, so `pnpm runner` refuses it, no job is sent to `AGENT_RUNNER` there, and `publicize-repo.sh` removes every runner first.

## What `pnpm runner` does

1. It builds an image from GitHub's runner image (`Dockerfile`).
1. It registers two runners, or as many as `pnpm runner <count>` names. Each runs in a container of its own and takes one job. When the job ends the container is gone, and a new one registers in its place.
1. It sets `AGENT_RUNNER`, so the four jobs come to the machine, and writes the time to the variable `AGENT_RUNNER_SEEN` each minute that GitHub lists one of its runners online.
1. It stops by itself when GitHub says the repository is public.

## What a job can reach

Each container holds none of the machine's files. It reaches the internet and neither the machine nor its network: its firewall (`firewall.sh`) refuses every private, multicast and broadcast address but its resolver's DNS port (decisions [A790a](../decisions/790.md)).

Where Docker cannot set a container's firewall, `pnpm runner` says so as it starts, and runs each container without the firewall. There an agent job steered by a web page or a package can reach each service the machine offers at `host.docker.internal` and each device on its network. Running `pnpm runner` there accepts that exposure.

## When the machine goes

An agent job goes to the machine only while `AGENT_RUNNER_SEEN` is under 3 minutes old (decisions [A755a](../decisions/755.md)), or when GitHub refuses the job that reads it, as it does once the account's Actions minutes are spent (decisions [A789a](../decisions/789.md)). So when the machine sleeps, loses its network or dies, or Docker ends, the agent jobs started 3 minutes later run on GitHub's runner. An agent job sent to the machine and not yet taken when it goes still waits for it. So does a job run again alone, such as a review held by the Claude usage limit, because it keeps the runner its run chose first.

`flag-idle.yml` looks for such a job every two hours while `AGENT_RUNNER` is set, and every six hours once it is deleted (`free-tier.md` [entry #766](../free-tier/766.md)). A build, fix round or review that has waited 10 minutes, with the heartbeat stale, is cancelled and its run is run again in full, so that the run chooses its runner again. That happens once for a ticket. The second time, the ticket is flagged `needs-human`, and the job waits until the machine is back, or until GitHub cancels it 24 hours after it was queued. A retro's job is never run again this way.

## Stopping `pnpm runner`

Ctrl-C stops `pnpm runner`. It then deletes `AGENT_RUNNER` and `AGENT_RUNNER_SEEN`, unless another machine's runner is online, kills its containers and removes its runners from GitHub, so the next agent job runs on GitHub's runner.
