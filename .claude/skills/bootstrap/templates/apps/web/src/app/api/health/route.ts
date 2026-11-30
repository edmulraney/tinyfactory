import { connection } from "next/server";
import { getHealth } from "@/domain/health";

export async function GET() {
  // Per request, so a response shows the server is up, not a file cached at build time.
  await connection();
  return Response.json(await getHealth(), { headers: { "Cache-Control": "no-store" } });
}
