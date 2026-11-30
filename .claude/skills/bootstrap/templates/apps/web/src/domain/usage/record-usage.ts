import { insertUsageEvent } from "./repository";
import type { UsageEvent } from "./types";

/** Call once the event has happened. Omit `accountId` for a visitor with no account. */
export async function recordUsage(event: UsageEvent, accountId?: string): Promise<void> {
  try {
    await insertUsageEvent(event, accountId);
  } catch (cause) {
    // Counting an action must never fail the action itself.
    console.error(`The usage event "${event}" could not be recorded`, cause);
  }
}
