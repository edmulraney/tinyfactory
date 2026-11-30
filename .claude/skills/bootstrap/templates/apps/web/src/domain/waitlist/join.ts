import { recordUsage } from "@/domain/usage";

import { insertEntry } from "./repository";
import type { JoinResult } from "./types";

// The longest address a mail server accepts.
const MAX_EMAIL_LENGTH = 254;
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export async function joinWaitlist(email: unknown): Promise<JoinResult> {
  // A server action's argument is untrusted input.
  if (typeof email !== "string") return { status: "invalid email" };
  const address = email.trim().toLowerCase();
  if (address.length > MAX_EMAIL_LENGTH || !EMAIL.test(address)) return { status: "invalid email" };
  try {
    // An address already on the list gets the same result as a new one, so the response reveals nobody on it.
    if (await insertEntry(address)) await recordUsage("waitlist joined");
    return { status: "joined" };
  } catch (cause) {
    console.error("The waitlist entry could not be saved", cause);
    return { status: "unavailable" };
  }
}
