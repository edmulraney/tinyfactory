// Reading the address reads the request, so this renders per request inside the page's Suspense boundary.
// `src/app/sign-in/link/route.ts` sends a visitor here when their link was used or has expired.
export async function LinkProblem({ searchParams }: { searchParams: Promise<{ link?: string | string[] }> }) {
  if ((await searchParams).link !== "expired") return null;
  return (
    <p role="alert" className="text-sm text-destructive">
      That sign-in link no longer works. Ask for a new one.
    </p>
  );
}
