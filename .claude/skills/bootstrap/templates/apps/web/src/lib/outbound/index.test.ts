import { afterEach, describe, expect, it, vi } from "vitest";
import { DEFAULT_TIMEOUT_MS, OutboundError, OutboundTimeout, outboundCall, outboundFetch } from "./index";

const hangingFetch = (_url: unknown, init?: RequestInit) =>
  new Promise<Response>((_, reject) => init?.signal?.addEventListener("abort", () => reject(init.signal?.reason)));

const settle = (call: Promise<Response>) => call.then(() => "resolved", (error: unknown) => error);

describe("outboundFetch", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it("returns the response, including an error status", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => Response.json({ message: "not found" }, { status: 404 })));
    const response = await outboundFetch("https://service.example/items/1");
    expect(response.status).toBe(404);
    expect(await response.json()).toEqual({ message: "not found" });
  });

  it("returns a response with no body", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => new Response(null, { status: 204 })));
    expect((await outboundFetch("https://service.example/items/1")).status).toBe(204);
  });

  it("throws an OutboundError when the request fails", async () => {
    const networkError = new TypeError("fetch failed");
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(networkError));
    const error = await settle(outboundFetch("https://service.example/items"));
    expect(error).toBeInstanceOf(OutboundError);
    expect(error).not.toBeInstanceOf(OutboundTimeout);
    expect(error).toMatchObject({ message: "The request to service.example failed", cause: networkError });
  });

  it("throws an OutboundError naming a relative URL when its request fails", async () => {
    const networkError = new TypeError("fetch failed");
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(networkError));
    const error = await settle(outboundFetch("/api/items"));
    expect(error).toBeInstanceOf(OutboundError);
    expect(error).toMatchObject({ message: "The request to /api/items failed", cause: networkError });
  });

  it("throws an OutboundTimeout when the service does not respond within 5 seconds", async () => {
    vi.useFakeTimers();
    vi.stubGlobal("fetch", vi.fn(hangingFetch));
    const call = settle(outboundFetch("https://service.example/items"));
    await vi.advanceTimersByTimeAsync(4_999);
    await expect(Promise.race([call, "waiting"])).resolves.toBe("waiting");
    await vi.advanceTimersByTimeAsync(1);
    const error = await call;
    expect(error).toBeInstanceOf(OutboundTimeout);
    expect(error).toMatchObject({ message: "service.example did not respond within 5000 ms" });
  });

  it("throws an OutboundError when the body stalls past the timeout", async () => {
    vi.useFakeTimers();
    const stalled = (_url: unknown, init?: RequestInit) => {
      const body = new ReadableStream({
        start: (controller) => init?.signal?.addEventListener("abort", () => controller.error(init.signal?.reason)),
      });
      return Promise.resolve(new Response(body));
    };
    vi.stubGlobal("fetch", vi.fn(stalled));
    const call = settle(outboundFetch("https://service.example/items"));
    await vi.advanceTimersByTimeAsync(5_000);
    expect(await call).toBeInstanceOf(OutboundError);
  });

  it("applies a shorter timeoutMs", async () => {
    vi.useFakeTimers();
    vi.stubGlobal("fetch", vi.fn(hangingFetch));
    const call = settle(outboundFetch("https://service.example/items", { timeoutMs: 1_000 }));
    await vi.advanceTimersByTimeAsync(1_000);
    expect(await call).toMatchObject({ message: "service.example did not respond within 1000 ms" });
  });

  it("applies a longer timeoutMs", async () => {
    vi.useFakeTimers();
    vi.stubGlobal("fetch", vi.fn(hangingFetch));
    const call = settle(outboundFetch("https://service.example/items", { timeoutMs: 30_000 }));
    await vi.advanceTimersByTimeAsync(29_999);
    await expect(Promise.race([call, "waiting"])).resolves.toBe("waiting");
    await vi.advanceTimersByTimeAsync(1);
    expect(await call).toMatchObject({ message: "service.example did not respond within 30000 ms" });
  });
});

describe("outboundCall", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it("returns the client's result", async () => {
    expect(await outboundCall("Service", Promise.resolve({ items: 3 }))).toEqual({ items: 3 });
  });

  it("rethrows the client's error", async () => {
    const clientError = new Error("not found");
    await expect(outboundCall("Service", Promise.reject(clientError))).rejects.toBe(clientError);
  });

  it("throws an OutboundTimeout when the client does not settle within the timeout", async () => {
    vi.useFakeTimers();
    const error = outboundCall("Service", new Promise(() => {})).catch((cause: unknown) => cause);
    await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS);
    expect(await error).toBeInstanceOf(OutboundTimeout);
    expect(await error).toMatchObject({ message: `Service did not respond within ${DEFAULT_TIMEOUT_MS} ms` });
  });

  it("returns the result of a call given a signal, and leaves the signal unaborted", async () => {
    let signal: AbortSignal | undefined;
    const result = await outboundCall("Service", async (given) => {
      signal = given;
      return { items: 3 };
    });
    expect(result).toEqual({ items: 3 });
    expect(signal?.aborted).toBe(false);
  });

  it("aborts the call's signal when the timeout runs out", async () => {
    vi.useFakeTimers();
    let signal: AbortSignal | undefined;
    const error = outboundCall("Service", (given) => {
      signal = given;
      return new Promise(() => {});
    }).catch((cause: unknown) => cause);
    await vi.advanceTimersByTimeAsync(DEFAULT_TIMEOUT_MS - 1);
    expect(signal?.aborted).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect(signal?.aborted).toBe(true);
    expect(await error).toBeInstanceOf(OutboundTimeout);
  });

  it("throws an OutboundTimeout when the client rejects with its own error on abort", async () => {
    vi.useFakeTimers();
    const sdk = (signal: AbortSignal) =>
      new Promise<never>((_, reject) =>
        signal.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError"))),
      );
    const error = outboundCall("Service", sdk, 1_000).catch((cause: unknown) => cause);
    await vi.advanceTimersByTimeAsync(1_000);
    expect(await error).toBeInstanceOf(OutboundTimeout);
    expect(await error).toMatchObject({ message: "Service did not respond within 1000 ms" });
  });
});
