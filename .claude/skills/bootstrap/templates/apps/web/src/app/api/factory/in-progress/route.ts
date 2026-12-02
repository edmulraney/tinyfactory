import { getInProgress } from "@/domain/factory";

/** What is in progress, for In progress. */
export async function GET() {
  return Response.json(await getInProgress());
}
