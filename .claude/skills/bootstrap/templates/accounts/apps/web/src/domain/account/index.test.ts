import { createHash } from "node:crypto";

import { connection, NextRequest, NextResponse } from "next/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { DEFAULT_TIMEOUT_MS, OutboundTimeout } from "@/lib/outbound";

import { authenticateRequest, finishSignInLink, getAccount, requireAccount, sendSignInLink, signOut, testSignInLink } from "./index";

// Neon Auth's SDK reads the request through next/headers, and a unit test has no request.
const sdk = vi.hoisted(() => ({ magicLink: vi.fn(), getSession: vi.fn(), signOut: vi.fn(), middleware: vi.fn() }));
vi.mock("@neondatabase/auth/next/server", () => ({
  createNeonAuth: () => ({
    signIn: { magicLink: sdk.magicLink },
    getSession: sdk.getSession,
    signOut: sdk.signOut,
    middleware: () => sdk.middleware,
  }),
}));
const replaceSignInLinkToken = vi.hoisted(() => vi.fn());
vi.mock("./repository", () => ({ replaceSignInLinkToken }));
vi.mock("next/server", async (importOriginal) => ({ ...(await importOriginal<typeof import("next/server")>()), connection: vi.fn() }));

const signedIn = { data: { session: { id: "s1" }, user: { id: "u1", email: "ada@example.com" } }, error: null };
const signedOut = { data: null, error: null };
// What Neon Auth's SDK answers for a request it refuses, with its own normalised `code`.
const refused = (status: number, code: string) => ({ data: null, error: { status, code, message: code, statusText: "" } });
const returnedLink = (query: string) => new URL(`https://app.example/sign-in/link?${query}`);
const pageRequest = () => new NextRequest("https://app.example/home", { headers: { cookie: "theme=light; session_data=expired" } });

let log: ReturnType<typeof vi.spyOn>;

beforeEach(() => {
  log = vi.spyOn(console, "error").mockImplementation(() => {});
});

afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
  vi.resetAllMocks();
  vi.restoreAllMocks();
});

describe("with Neon Auth configured", () => {
  beforeEach(() => {
    vi.stubEnv("NEON_AUTH_BASE_URL", "https://ep-example.neonauth.example/neondb/auth");
    vi.stubEnv("NEON_AUTH_COOKIE_SECRET", "a-secret-for-unit-tests-of-32-characters");
  });

  describe("getAccount", () => {
    it("returns the signed-in account", async () => {
      sdk.getSession.mockResolvedValue(signedIn);
      expect(await getAccount()).toEqual({ id: "u1", email: "ada@example.com" });
    });

    it("returns null for a signed-out visitor, and logs nothing", async () => {
      sdk.getSession.mockResolvedValue(signedOut);
      expect(await getAccount()).toBeNull();
      expect(log).not.toHaveBeenCalled();
    });

    it("does not read the session before connection() resolves, as in a build it never does", async () => {
      vi.mocked(connection).mockReturnValue(new Promise(() => {}));
      void getAccount();
      await new Promise((resolve) => setTimeout(resolve));
      expect(sdk.getSession).not.toHaveBeenCalled();
    });

    it.each([
      ["Neon Auth throws", () => sdk.getSession.mockRejectedValue(new Error("fetch failed"))],
      ["Neon Auth returns an error", () => sdk.getSession.mockResolvedValue({ data: null, error: { status: 500, message: "unavailable" } })],
    ])("returns null when %s, and logs the error", async (_, mockSession) => {
      mockSession();
      expect(await getAccount()).toBeNull();
      expect(log).toHaveBeenCalledOnce();
    });

    it("returns null when Neon Auth does not respond within the timeout, and logs the error", async () => {
      vi.useFakeTimers();
      sdk.getSession.mockReturnValue(new Promise(() => {}));
      const account = getAccount();
      await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS);
      expect(await account).toBeNull();
      expect(log).toHaveBeenCalledOnce();
    });
  });

  describe("sendSignInLink", () => {
    it("has Neon Auth send a link that returns to the app's own address in full", async () => {
      sdk.magicLink.mockResolvedValue({ data: { status: true }, error: null });
      expect(await sendSignInLink("ada@example.com", "https://app.example")).toBe("sent");
      expect(sdk.magicLink).toHaveBeenCalledWith({ email: "ada@example.com", callbackURL: "https://app.example/sign-in/link" });
    });

    it("answers an address Neon Auth refuses as refused, and logs nothing", async () => {
      sdk.magicLink.mockResolvedValue(refused(400, "email_address_invalid"));
      expect(await sendSignInLink("ada@", "https://app.example")).toBe("email refused");
      expect(log).not.toHaveBeenCalled();
    });

    it.each([
      ["Neon Auth refuses for another reason", () => sdk.magicLink.mockResolvedValue(refused(404, "not_found"))],
      ["Neon Auth throws", () => sdk.magicLink.mockRejectedValue(new Error("socket hang up"))],
    ])("answers unreachable when %s, and logs why", async (_, mockLink) => {
      mockLink();
      expect(await sendSignInLink("ada@example.com", "https://app.example")).toBe("unreachable");
      expect(log).toHaveBeenCalledOnce();
    });

    it("answers unreachable when Neon Auth does not respond within the timeout", async () => {
      vi.useFakeTimers();
      sdk.magicLink.mockReturnValue(new Promise(() => {}));
      const result = sendSignInLink("ada@example.com", "https://app.example");
      await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS);
      expect(await result).toBe("unreachable");
    });
  });

  describe("finishSignInLink", () => {
    it("signs in a returning link by trading its one-use code for the session", async () => {
      sdk.getSession.mockResolvedValue(signedIn);
      expect(await finishSignInLink(returnedLink("neon_auth_session_verifier=ml-1"))).toBe(true);
      expect(sdk.getSession).toHaveBeenCalledWith({ query: { neon_auth_session_verifier: "ml-1" } });
    });

    it("signs nobody in when a link returns with no code, as a used or expired one does, and asks Neon Auth nothing", async () => {
      expect(await finishSignInLink(returnedLink("error=INVALID_TOKEN"))).toBe(false);
      expect(sdk.getSession).not.toHaveBeenCalled();
    });

    it("signs nobody in when Neon Auth trades the code for no session, and logs it", async () => {
      sdk.getSession.mockResolvedValue(signedOut);
      expect(await finishSignInLink(returnedLink("neon_auth_session_verifier=ml-used"))).toBe(false);
      expect(log).toHaveBeenCalledOnce();
    });

    it("signs nobody in when Neon Auth does not respond within the timeout", async () => {
      vi.useFakeTimers();
      sdk.getSession.mockReturnValue(new Promise(() => {}));
      const result = finishSignInLink(returnedLink("neon_auth_session_verifier=ml-1"));
      await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS);
      expect(await result).toBe(false);
    });
  });

  describe("testSignInLink, for the end-to-end tests", () => {
    beforeEach(() => {
      vi.stubEnv("VERCEL_ENV", "preview");
      replaceSignInLinkToken.mockResolvedValue(true);
    });

    it("answers with a link whose token Neon Auth finds by the hash it holds for the address", async () => {
      const link = new URL((await testSignInLink("visitor-1@example.com", "https://app.example")) ?? "");
      expect(link.origin + link.pathname).toBe("https://ep-example.neonauth.example/neondb/auth/magic-link/verify");
      expect(link.searchParams.get("callbackURL")).toBe("https://app.example/sign-in/link");
      const stored = createHash("sha256").update(link.searchParams.get("token") ?? "").digest("base64url");
      expect(replaceSignInLinkToken).toHaveBeenCalledWith("visitor-1@example.com", stored);
    });

    it("answers with nothing in production, and does not look", async () => {
      vi.stubEnv("VERCEL_ENV", "production");
      expect(await testSignInLink("visitor-1@example.com", "https://app.example")).toBeNull();
      expect(replaceSignInLinkToken).not.toHaveBeenCalled();
    });

    it("answers with nothing for an address somebody could own, and does not look", async () => {
      expect(await testSignInLink("ada@gmail.com", "https://app.example")).toBeNull();
      expect(replaceSignInLinkToken).not.toHaveBeenCalled();
    });

    it("answers with nothing when no link was sent to the address", async () => {
      replaceSignInLinkToken.mockResolvedValue(false);
      expect(await testSignInLink("visitor-1@example.com", "https://app.example")).toBeNull();
    });
  });

  describe("signOut", () => {
    it("signs out", async () => {
      sdk.signOut.mockResolvedValue({ data: { success: true }, error: null });
      await signOut();
      expect(sdk.signOut).toHaveBeenCalledOnce();
    });

    it("throws when Neon Auth does not sign out, so nobody is told they are signed out", async () => {
      sdk.signOut.mockResolvedValue(refused(500, "internal_error"));
      await expect(signOut()).rejects.toThrow("Neon Auth did not sign out");
    });

    it("throws when Neon Auth does not respond within the timeout", async () => {
      vi.useFakeTimers();
      sdk.signOut.mockReturnValue(new Promise(() => {}));
      const rejected = expect(signOut()).rejects.toThrow(OutboundTimeout);
      await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS);
      await rejected;
    });
  });

  describe("requireAccount", () => {
    it("returns the signed-in account", async () => {
      sdk.getSession.mockResolvedValue(signedIn);
      expect(await requireAccount()).toEqual({ id: "u1", email: "ada@example.com" });
    });

    it("redirects a signed-out visitor to sign in", async () => {
      sdk.getSession.mockResolvedValue(signedOut);
      await expect(requireAccount()).rejects.toMatchObject({ digest: expect.stringContaining(";/sign-in;") });
    });
  });

  describe("authenticateRequest", () => {
    it("returns Neon Auth's redirect to sign in unchanged", async () => {
      const redirect = NextResponse.redirect("https://app.example/sign-in");
      sdk.middleware.mockResolvedValue(redirect);
      expect(await authenticateRequest(pageRequest())).toBe(redirect);
    });

    it("returns Neon Auth's response unchanged when it renewed no cookie", async () => {
      const allowed = NextResponse.next();
      sdk.middleware.mockResolvedValue(allowed);
      expect(await authenticateRequest(pageRequest())).toBe(allowed);
    });

    it("passes a renewed cookie on to the page as well as to the browser", async () => {
      const allowed = NextResponse.next();
      // Appended after the response was made, as Neon Auth's middleware does.
      allowed.headers.append("set-cookie", "session_data=renewed; Path=/; Max-Age=300; HttpOnly; Secure; SameSite=Lax");
      sdk.middleware.mockResolvedValue(allowed);

      const response = await authenticateRequest(pageRequest());

      expect(response.headers.getSetCookie()).toEqual(["session_data=renewed; Path=/; Max-Age=300; HttpOnly; Secure; SameSite=Lax"]);
      // How Next.js carries the request headers a proxy rewrites on to the page.
      expect(response.headers.get("x-middleware-request-cookie")).toBe("theme=light; session_data=renewed");
    });

    it("rejects when Neon Auth does not respond within the timeout", async () => {
      vi.useFakeTimers();
      sdk.middleware.mockReturnValue(new Promise(() => {}));
      const rejected = expect(authenticateRequest(pageRequest())).rejects.toThrow("Neon Auth did not respond");
      await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS);
      await rejected;
    });
  });
});

describe("with no Neon Auth configured", () => {
  beforeEach(() => {
    vi.stubEnv("NEON_AUTH_BASE_URL", undefined);
    vi.stubEnv("NEON_AUTH_COOKIE_SECRET", undefined);
  });

  it("returns no account", async () => {
    expect(await getAccount()).toBeNull();
  });

  it("sends no sign-in link, signs in no returning one, and has none to give a test", async () => {
    expect(await sendSignInLink("ada@example.com", "https://app.example")).toBe("unreachable");
    expect(await finishSignInLink(returnedLink("neon_auth_session_verifier=ml-1"))).toBe(false);
    expect(await testSignInLink("visitor-1@example.com", "https://app.example")).toBeNull();
    expect(replaceSignInLinkToken).not.toHaveBeenCalled();
  });

  it("redirects every request for a page that needs an account to sign in", async () => {
    const response = await authenticateRequest(pageRequest());
    expect(response.headers.get("location")).toBe("https://app.example/sign-in");
  });
});
