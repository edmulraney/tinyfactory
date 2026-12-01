// Long enough for a suspended Neon database to wake, and shorter than the factory's 10-second health check.
export const DEFAULT_TIMEOUT_MS = 5_000;

export class OutboundError extends Error {}

/** Lets a caller tell a timeout from a failed request. */
export class OutboundTimeout extends OutboundError {}

type OutboundInit = Omit<RequestInit, "signal"> & {
  timeoutMs?: number;
};

/** Throws an `OutboundError` if the whole response, body included, does not arrive within the timeout. Error statuses are returned, not thrown. */
export async function outboundFetch(
  url: string | URL,
  { timeoutMs = DEFAULT_TIMEOUT_MS, ...init }: OutboundInit = {},
): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(url, { ...init, signal: controller.signal });
    // Read the body inside the timeout: headers can arrive and the body still stall.
    const body = await response.arrayBuffer();
    return new Response(body.byteLength ? body : null, response);
  } catch (cause) {
    // `new URL` throws on a relative URL.
    const host = URL.canParse(url) ? new URL(url).host : String(url);
    if (controller.signal.aborted) throw new OutboundTimeout(`${host} did not respond within ${timeoutMs} ms`, { cause });
    throw new OutboundError(`The request to ${host} failed`, { cause });
  } finally {
    clearTimeout(timer);
  }
}

/**
 * The same timeout for an SDK that makes its own requests. A function is given a signal that aborts when the timeout runs out, so an SDK that takes one cancels its request.
 * A promise has already started: the timeout stops the wait, and its request runs on.
 */
export async function outboundCall<T>(
  service: string,
  call: Promise<T> | ((signal: AbortSignal) => Promise<T>),
  timeoutMs = DEFAULT_TIMEOUT_MS,
): Promise<T> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      const error = new OutboundTimeout(`${service} did not respond within ${timeoutMs} ms`);
      // Reject before aborting, so the race throws this error and not the one the SDK throws on abort.
      reject(error);
      controller.abort(error);
    }, timeoutMs);
  });
  try {
    return await Promise.race([typeof call === "function" ? call(controller.signal) : call, timeout]);
  } finally {
    clearTimeout(timer);
  }
}
