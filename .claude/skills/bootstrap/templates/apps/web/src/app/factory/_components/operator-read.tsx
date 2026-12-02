"use client";

import { useQueryErrorResetBoundary } from "@tanstack/react-query";
import { catchError } from "next/error";
import type { ReactNode } from "react";

import { GitHubUnreachable } from "./github-unreachable";

type ReadFailedProps = { onRetry: () => void };

// The app's own route failed: the panel's place says so, and Retry reads again (ARCHITECTURE.md).
const ReadFailed = catchError(({ onRetry }: ReadFailedProps, { retry }) => (
  <aside aria-label="Operator" className="hidden w-80 shrink-0 border-l p-4 sm:block">
    <GitHubUnreachable
      onRetry={() => {
        onRetry();
        retry();
      }}
    />
  </aside>
));

type OperatorReadProps = { children: ReactNode };

/** Around the operator's panel, which reads with `useSuspenseQuery`. */
export function OperatorRead({ children }: OperatorReadProps) {
  const { reset } = useQueryErrorResetBoundary();
  return <ReadFailed onRetry={reset}>{children}</ReadFailed>;
}
