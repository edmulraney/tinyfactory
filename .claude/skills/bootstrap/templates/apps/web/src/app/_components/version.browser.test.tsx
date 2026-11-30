// @vitest-environment happy-dom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { act, Suspense } from "react";
import { createRoot } from "react-dom/client";
import { expect, it, vi } from "vitest";

import { Version } from "./version";

// Error boundaries only catch in the browser, so this test renders in a DOM.
it("renders the rest of the page when the health request fails", async () => {
  vi.stubGlobal("IS_REACT_ACT_ENVIRONMENT", true);
  let rejectFetch!: (reason: Error) => void;
  vi.stubGlobal("fetch", () => new Promise((_, reject) => (rejectFetch = reject)));
  // TanStack Query retries three times by default, seconds apart.
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const page = document.body.appendChild(document.createElement("div"));
  await act(async () =>
    createRoot(page).render(
      <QueryClientProvider client={queryClient}>
        <h1>The waitlist</h1>
        <Suspense fallback="Reading the version">
          <Version />
        </Suspense>
      </QueryClientProvider>,
    ),
  );
  expect(page.textContent).toBe("The waitlistReading the version");

  await act(async () => rejectFetch(new Error("fetch failed")));

  expect(page.textContent).toBe("The waitlist");
});
