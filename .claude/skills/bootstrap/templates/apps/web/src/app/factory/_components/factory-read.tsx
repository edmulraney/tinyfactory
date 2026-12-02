"use client";

import { useQueryErrorResetBoundary } from "@tanstack/react-query";
import { catchError } from "next/error";
import type { ComponentProps, ReactNode } from "react";

import { FactoryFrame } from "./factory-frame";
import { GitHubUnreachable } from "./github-unreachable";

type Page = ComponentProps<typeof FactoryFrame>["page"];
type ReadFailedProps = { page: Page; onRetry: () => void };

// The app's own route failed: the page says so as it does for GitHub, and Retry reads again once the
// query cache lets the failed read run again (ARCHITECTURE.md).
const ReadFailed = catchError(({ page, onRetry }: ReadFailedProps, { retry }) => (
  <FactoryFrame page={page} waiting={null}>
    <GitHubUnreachable
      onRetry={() => {
        onRetry();
        retry();
      }}
    />
  </FactoryFrame>
));

type FactoryReadProps = { page: Page; children: ReactNode };

/** Around a factory page's content, which reads with `useSuspenseQuery`. */
export function FactoryRead({ page, children }: FactoryReadProps) {
  const { reset } = useQueryErrorResetBoundary();
  return (
    <ReadFailed page={page} onRetry={reset}>
      {children}
    </ReadFailed>
  );
}
