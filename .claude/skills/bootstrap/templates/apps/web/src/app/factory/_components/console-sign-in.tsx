import { Button } from "@/components/ui/button";

/** A factory page to a visitor not signed in to the console: the sign-in, and nothing of the factory. */
export function ConsoleSignIn() {
  return (
    <main className="flex flex-1 items-start justify-center px-6 py-32">
      {/* A form, not a Link, which Next.js would fetch in the background and so start a sign-in of its own. */}
      <form action="/factory/sign-in">
        <Button type="submit" size="lg">
          Sign in with GitHub
        </Button>
      </form>
    </main>
  );
}
