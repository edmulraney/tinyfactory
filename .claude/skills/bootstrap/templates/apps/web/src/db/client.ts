import "server-only";
import { neonConfig } from "@neondatabase/serverless";
import { drizzle } from "drizzle-orm/neon-http";
import { outboundFetch } from "@/lib/outbound";

// The HTTP driver takes its fetch only as a global setting.
neonConfig.fetchFunction = outboundFetch;

// Built per call: the HTTP driver holds no connection, and a build or a local run with no
// DATABASE_URL must still import the queries.
export function db() {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set");
  return drizzle(url);
}
