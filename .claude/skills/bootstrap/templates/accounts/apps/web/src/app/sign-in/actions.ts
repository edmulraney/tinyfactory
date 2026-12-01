"use server";

import { headers } from "next/headers";
import { redirect } from "next/navigation";

import { SIGN_IN_PATH, sendSignInLink, signOut } from "@/domain/account";

import type { SignInLinkState } from "./_components/sign-in-link-form";

export async function askForSignInLink(_previous: SignInLinkState, form: FormData): Promise<SignInLinkState> {
  const email = String(form.get("email") ?? "");
  // A browser names the page's own address as the origin of a form it posts, and Next.js rejects a server action
  // posted from any other, so the link returns to the address the visitor is on.
  const origin = (await headers()).get("origin") ?? "";
  return { result: await sendSignInLink(email, origin), email };
}

export async function signOutOfAccount() {
  await signOut();
  redirect(SIGN_IN_PATH);
}
