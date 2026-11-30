import { db } from "@/db/client";
import { waitlistEntries } from "@/db/schema";

/** Returns `false` for an address already on the list. */
export async function insertEntry(email: string): Promise<boolean> {
  const added = await db().insert(waitlistEntries).values({ email }).onConflictDoNothing().returning({ email: waitlistEntries.email });
  return added.length > 0;
}
