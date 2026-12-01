"use client";

import { useActionState } from "react";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import type { SendSignInLinkResult } from "@/domain/account";

import { askForSignInLink } from "../actions";

export type SignInLinkState = { result: SendSignInLinkResult; email: string } | null;

const ERROR_MESSAGES: Record<Exclude<SendSignInLinkResult, "sent">, string> = {
  "email refused": "That does not look like an email address.",
  unreachable: "The sign-in service cannot be reached. Try again in a minute.",
};

export function SignInLinkForm() {
  const [state, submit, pending] = useActionState(askForSignInLink, null);

  if (state?.result === "sent") {
    return (
      <div role="status" className="flex flex-col gap-2">
        <p className="font-medium">Check your email</p>
        <p className="text-sm text-muted-foreground">
          We sent a sign-in link to <span className="font-medium text-foreground">{state.email}</span>. It works once.
        </p>
      </div>
    );
  }

  return (
    <form action={submit} className="flex flex-col gap-3">
      <Label htmlFor="email">Email address</Label>
      <Input
        id="email"
        name="email"
        type="email"
        autoComplete="email"
        required
        // React clears a form once its action has run; the key puts the typed address back.
        key={state?.email}
        defaultValue={state?.email}
        aria-describedby={state ? "email-error" : undefined}
      />
      {state && (
        <p id="email-error" role="alert" className="text-sm text-destructive">
          {ERROR_MESSAGES[state.result]}
        </p>
      )}
      <Button type="submit" disabled={pending}>
        Email me a sign-in link
      </Button>
    </form>
  );
}
