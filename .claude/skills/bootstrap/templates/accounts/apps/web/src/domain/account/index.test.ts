import { connection, NextRequest, NextResponse } from "next/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { DEFAULT_TIMEOUT_MS } from "@/lib/outbound";

import { authenticateRequest, getAccount, requireAccount } from "./index";

// Neon Auth's SDK reads the request through next/headers, and a unit test has no request.
const sdk = vi.hoisted(() => ({ getSession: vi.fn(), middleware: vi.fn() }));
vi.mock("@neondatabase/auth/next/server", () => ({
  createNeonAuth: () => ({ getSession: sdk.getSession, middleware: () => sdk.middleware }),
}));
vi.mock("next/server", async (importOriginal) => ({ ...(await importOriginal<typeof import("next/server")>()), connection: vi.fn() }));

const signedIn = { data: { session: { id: "s1" }, user: { id: "u1", email: "ada@example.com" } }, error: null };
const signedOut = { data: null, error: null };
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

  it("redirects every request for a page that needs an account to sign in", async () => {
    const response = await authenticateRequest(pageRequest());
    expect(response.headers.get("location")).toBe("https://app.example/sign-in");
  });
});
