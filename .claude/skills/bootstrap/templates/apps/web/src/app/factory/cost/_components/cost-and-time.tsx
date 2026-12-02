"use client";

import { useSuspenseQuery } from "@tanstack/react-query";
import { notFound } from "next/navigation";
import { useId } from "react";

import { ConsoleSignIn } from "@/app/factory/_components/console-sign-in";
import { FactoryFrame } from "@/app/factory/_components/factory-frame";
import { duration, usd } from "@/app/factory/_components/format";
import { GitHubUnreachable } from "@/app/factory/_components/github-unreachable";
import { useWaiting } from "@/app/factory/_components/use-waiting";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";

import { costQuery } from "./cost-query";
import { WeekUsage } from "./week-usage";

const NUMBER = new Intl.NumberFormat("en-US");

/** Cost and time: what today's merged tickets cost and took, each agent's sessions on them, and this week's usage. */
export function CostAndTime() {
  const { data, refetch } = useSuspenseQuery(costQuery);
  const waiting = useWaiting();
  const [spent, mergedHeading, agentsHeading] = [useId(), useId(), useId()];

  if (data.status === "signed out") return <ConsoleSignIn />;
  if (data.status === "not found") notFound();
  if (data.status === "unreachable") {
    return (
      <FactoryFrame page="Cost and time" waiting={waiting}>
        <h1 className="text-3xl font-semibold tracking-tight">Cost and time</h1>
        <GitHubUnreachable onRetry={() => void refetch()} />
      </FactoryFrame>
    );
  }
  const { spentUsd, merged, agents, week } = data;
  return (
    <FactoryFrame page="Cost and time" waiting={waiting}>
      <h1 className="text-3xl font-semibold tracking-tight">Cost and time</h1>
      <div className="flex flex-col gap-1.5">
        <p id={spent} className="text-sm font-medium text-muted-foreground">
          Spent today
        </p>
        <p aria-labelledby={spent} className="text-5xl leading-none font-semibold tracking-tighter tabular-nums sm:text-6xl">
          {usd(spentUsd)}
        </p>
        {merged.length > 0 && (
          <p className="text-sm tabular-nums">
            {merged.length} {merged.length === 1 ? "ticket" : "tickets"} merged
          </p>
        )}
      </div>
      <WeekUsage week={week} />
      <section aria-labelledby={mergedHeading} className="flex flex-col gap-3">
        <h2 id={mergedHeading} className="flex items-baseline gap-2 text-lg font-semibold tracking-tight">
          Merged today
          {merged.length > 0 && <span className="text-sm font-normal text-muted-foreground tabular-nums">{merged.length}</span>}
        </h2>
        {merged.length === 0 ? (
          <p className="text-muted-foreground">Nothing merged today.</p>
        ) : (
          <Table aria-labelledby={mergedHeading}>
            <TableHeader>
              <TableRow>
                <TableHead>Ticket</TableHead>
                <TableHead className="text-right">Cost</TableHead>
                <TableHead className="text-right">Time</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {merged.map((ticket) => (
                <TableRow key={ticket.number}>
                  <TableCell className="whitespace-normal">
                    <span className="text-muted-foreground tabular-nums">#{ticket.number}</span>{" "}
                    <a href={ticket.url} className="hover:underline hover:underline-offset-4">
                      {ticket.title}
                    </a>
                  </TableCell>
                  <TableCell className="text-right">
                    <span className="tabular-nums">{usd(ticket.costUsd)}</span>
                  </TableCell>
                  <TableCell className="text-right">
                    <span className="tabular-nums">{ticket.seconds === null ? "" : duration(ticket.seconds)}</span>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </section>
      {agents.length > 0 && (
        <section aria-labelledby={agentsHeading} className="flex flex-col gap-3">
          <h2 id={agentsHeading} className="text-lg font-semibold tracking-tight">
            Agents today
          </h2>
          <Table aria-labelledby={agentsHeading}>
            <TableHeader>
              <TableRow>
                <TableHead>Agent</TableHead>
                <TableHead className="text-right">Sessions</TableHead>
                <TableHead className="text-right">Turns</TableHead>
                <TableHead className="text-right">Max context</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {agents.map(({ agent, sessions, turns, contextTokens }) => (
                <TableRow key={agent}>
                  <TableCell className="whitespace-normal">{agent}</TableCell>
                  <TableCell className="text-right">
                    <span className="tabular-nums">{sessions}</span>
                  </TableCell>
                  <TableCell className="text-right">
                    <span className="tabular-nums">{NUMBER.format(turns)}</span>
                  </TableCell>
                  <TableCell className="text-right">
                    <span className="tabular-nums">{contextTokens === null ? "" : `${Math.round(contextTokens / 1000)}k tokens`}</span>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </section>
      )}
    </FactoryFrame>
  );
}
