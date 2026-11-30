import { defaultShouldDehydrateQuery, environmentManager, QueryClient } from "@tanstack/react-query";

function makeQueryClient() {
  return new QueryClient({
    defaultOptions: {
      // Data prefetched on the server stays fresh on arrival, so the browser does not refetch it at once.
      queries: { staleTime: 60_000 },
      dehydrate: {
        // Server components prefetch without awaiting, so pending queries are dehydrated too.
        shouldDehydrateQuery: (query) => defaultShouldDehydrateQuery(query) || query.state.status === "pending",
        // Next.js inspects its own errors to detect dynamic rendering, and redacts errors itself.
        shouldRedactErrors: () => false,
      },
    },
  });
}

let browserQueryClient: QueryClient | undefined;

// A new client per server request, so no data leaks between requests; one shared client in the browser.
export function getQueryClient(): QueryClient {
  if (environmentManager.isServer()) return makeQueryClient();
  browserQueryClient ??= makeQueryClient();
  return browserQueryClient;
}
