import { useId } from "react";

import { duration } from "@/app/factory/_components/format";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import type { TicketInProgress } from "@/domain/factory";

type TicketCardProps = { ticket: TicketInProgress };

/** A ticket in progress, which opens it on GitHub: its agent, its pull request and how long it has been in progress. */
export function TicketCard({ ticket }: TicketCardProps) {
  const { number, title, url, agent, pullRequest, seconds } = ticket;
  const heading = useId();
  const parts = [number === null ? null : `#${number}`, agent].filter(Boolean);
  return (
    <article aria-labelledby={heading}>
      <Card>
        <CardHeader>
          <CardTitle>
            <h2 id={heading}>
              <a href={url} className="hover:underline hover:underline-offset-4">
                {title}
              </a>
            </h2>
          </CardTitle>
          <CardDescription>
            {parts.map((part) => `${part} · `)}
            {pullRequest ? (
              <a href={pullRequest.url} className="text-foreground underline underline-offset-4">
                pull request #{pullRequest.number}
              </a>
            ) : (
              "no pull request yet"
            )}
            {seconds !== null && (
              <>
                {" · in progress for "}
                <span className="tabular-nums">{duration(seconds)}</span>
              </>
            )}
          </CardDescription>
        </CardHeader>
      </Card>
    </article>
  );
}
