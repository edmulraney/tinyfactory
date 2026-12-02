"use client";

import { useSuspenseQuery } from "@tanstack/react-query";
import { notFound } from "next/navigation";
import { useId } from "react";

import { ConsoleSignIn } from "@/app/factory/_components/console-sign-in";
import { FactoryFrame } from "@/app/factory/_components/factory-frame";
import { GitHubUnreachable } from "@/app/factory/_components/github-unreachable";
import { useWaiting } from "@/app/factory/_components/use-waiting";
import { cn } from "@/lib/utils";

import { inProgressQuery } from "./in-progress-query";
import { TicketCard } from "./ticket-card";

/** In progress: the slots in use, and a card for each ticket that holds one. */
export function InProgress() {
  const { data, refetch } = useSuspenseQuery(inProgressQuery);
  const waiting = useWaiting();
  const slots = useId();

  if (data.status === "signed out") return <ConsoleSignIn />;
  if (data.status === "not found") notFound();
  if (data.status === "unreachable") {
    return (
      <FactoryFrame page="In progress" waiting={waiting}>
        <h1 className="text-3xl font-semibold tracking-tight">In progress</h1>
        <GitHubUnreachable onRetry={() => void refetch()} />
      </FactoryFrame>
    );
  }
  const { limit, tickets } = data;
  return (
    <FactoryFrame page="In progress" waiting={waiting}>
      <h1 className="text-3xl font-semibold tracking-tight">In progress</h1>
      <div className="flex max-w-md flex-col gap-2">
        <p id={slots} className="text-sm font-medium tabular-nums">
          {tickets.length} of {limit} slots in use
        </p>
        <div role="img" aria-labelledby={slots} className="flex gap-1">
          {Array.from({ length: Math.max(limit, tickets.length) }, (_, slot) => (
            <span key={slot} className={cn("h-2 flex-1 rounded-full", slot < tickets.length ? "bg-chart-5" : "bg-chart-1")} />
          ))}
        </div>
      </div>
      {tickets.length === 0 ? (
        <p className="text-muted-foreground">Nothing is in progress.</p>
      ) : (
        <div className="flex flex-col gap-3">
          {tickets.map((ticket) => (
            <TicketCard key={ticket.pullRequest?.number ?? ticket.number} ticket={ticket} />
          ))}
        </div>
      )}
    </FactoryFrame>
  );
}
