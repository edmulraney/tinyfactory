import type { Metadata } from "next";
import { Suspense } from "react";

import { LinkProblem } from "./_components/link-problem";
import { SignInLinkForm } from "./_components/sign-in-link-form";
import { SignedIn } from "./_components/signed-in";

export const metadata: Metadata = { title: "Sign in" };

export default function SignIn({ searchParams }: { searchParams: Promise<{ link?: string | string[] }> }) {
  return (
    <div className="flex flex-1 flex-col font-sans">
      <main className="mx-auto flex w-full max-w-sm flex-1 flex-col gap-6 px-6 py-16">
        <h1 className="text-2xl font-semibold tracking-tight">Sign in</h1>
        <Suspense>
          <SignedIn />
          <LinkProblem searchParams={searchParams} />
        </Suspense>
        <SignInLinkForm />
        <p className="text-sm text-muted-foreground">No account yet? Your first sign-in makes one.</p>
      </main>
    </div>
  );
}
