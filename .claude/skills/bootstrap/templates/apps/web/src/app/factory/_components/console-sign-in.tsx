import { Button } from "@/components/ui/button";

/** A factory page to a visitor not signed in to the console: the sign-in, and nothing of the factory. */
export function ConsoleSignIn() {
  return (
    <main className="flex flex-1 items-start justify-center px-6 py-32">
      <div className="flex max-w-prose flex-col items-center gap-6 text-center">
        <div className="flex flex-col gap-2">
          <h1 className="text-3xl font-semibold tracking-tight">Factory console</h1>
          <p className="text-muted-foreground">It shows what waits for this product&apos;s owner and what its factory is building. Only the GitHub account that owns the product&apos;s repository can sign in.</p>
        </div>
        {/* A form, not a Link, which Next.js would fetch in the background and so start a sign-in of its own. */}
        <form action="/factory/sign-in">
          <Button type="submit" size="lg">
            Sign in with GitHub
          </Button>
        </form>
      </div>
    </main>
  );
}
