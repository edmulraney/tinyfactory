import { pgTable, text, timestamp } from "drizzle-orm/pg-core";

export const waitlistEntries = pgTable("waitlist_entries", {
  email: text("email").primaryKey(),
  joinedAt: timestamp("joined_at", { withTimezone: true }).defaultNow().notNull(),
});

// No primary key: a user repeats the same event, and nothing refers to one row (ARCHITECTURE.md, "Usage").
export const usageEvents = pgTable("usage_events", {
  accountId: text("account_id"),
  event: text("event").notNull(),
  occurredAt: timestamp("occurred_at", { withTimezone: true }).defaultNow().notNull(),
});
