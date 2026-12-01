import type { ReactNode } from "react";
import { prerender } from "react-dom/static.edge";
import { onTestFinished } from "vitest";

import { QueryProvider } from "@/lib/query/query-provider";

/**
 * For a test: renders a page as the server does, inside the root layout's providers, into the document for Testing
 * Library to query until the test finishes. Unlike Testing Library's `render`, it waits for each async Server Component.
 */
export async function renderOnServer(page: ReactNode) {
  // Infinity: React would otherwise send a large section apart, for a script the test never runs to put in place.
  const { prelude } = await prerender(<QueryProvider>{page}</QueryProvider>, { progressiveChunkSize: Infinity });
  const container = document.body.appendChild(document.createElement("div"));
  container.innerHTML = await new Response(prelude).text();
  onTestFinished(() => container.remove());
}
