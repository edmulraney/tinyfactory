import type { NextRequest } from "next/server";
import { redirect } from "next/navigation";
import { prerender } from "react-dom/static";
import { beforeEach, expect, it, vi } from "vitest";

import { finishSignInLink, getAccount } from "@/domain/account";

import { GET as openSignInLink } from "./link/route";
import SignIn from "./page";

vi.mock("@/domain/account", () => ({
  SIGN_IN_PATH: "/sign-in",
  finishSignInLink: vi.fn(),
  getAccount: vi.fn(),
  sendSignInLink: vi.fn(),
  signOut: vi.fn(),
}));
vi.mock("next/navigation", () => ({ redirect: vi.fn() }));

beforeEach(() => {
  vi.mocked(getAccount).mockResolvedValue(null);
});

const LINK_PROBLEM = "That sign-in link no longer works. Ask for a new one.";

async function renderSignIn(searchParams: Record<string, string>) {
  const { prelude } = await prerender(<SignIn searchParams={Promise.resolve(searchParams)} />);
  return new Response(prelude).text();
}

async function openLink(address: string) {
  vi.mocked(redirect).mockClear();
  await openSignInLink({ nextUrl: new URL(address) } as NextRequest);
  return new URL(vi.mocked(redirect).mock.calls[0][0], address);
}

it("sends a visitor whose link no longer works back to sign in, where the page says so", async () => {
  vi.mocked(finishSignInLink).mockResolvedValue(false);
  const landed = await openLink("https://app.example/sign-in/link?error=INVALID_TOKEN");
  expect(landed.pathname).toBe("/sign-in");

  const page = await renderSignIn(Object.fromEntries(landed.searchParams));
  expect(page).toContain("Email me a sign-in link");
  expect(page).toContain(LINK_PROBLEM);
});

it("offers an email field and a link, and no password", async () => {
  const page = await renderSignIn({});
  expect(page).toContain('type="email"');
  expect(page).toContain("Email me a sign-in link");
  expect(page).not.toContain('type="password"');
  expect(page).not.toMatch(/password/i);
});

it("says nothing of a link on the page a visitor opens to sign in", async () => {
  const page = await renderSignIn({});
  expect(page).toContain("Email me a sign-in link");
  expect(page).not.toContain(LINK_PROBLEM);
});

it("brings a visitor whose link signed them in back to the page, which says who they are and offers to sign out", async () => {
  vi.mocked(finishSignInLink).mockResolvedValue(true);
  const landed = await openLink("https://app.example/sign-in/link?neon_auth_session_verifier=ml-1");
  expect(landed.pathname + landed.search).toBe("/sign-in");

  vi.mocked(getAccount).mockResolvedValue({ id: "u1", email: "ada@example.com" });
  const page = await renderSignIn({});
  expect(page).toContain("You are signed in as");
  expect(page).toContain("ada@example.com");
  expect(page).toContain("Sign out");
});

it("offers no way to sign out to a visitor who is not signed in", async () => {
  const page = await renderSignIn({});
  expect(page).not.toContain("You are signed in as");
  expect(page).not.toContain("Sign out");
});
