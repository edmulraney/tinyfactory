import { getNeedsMe } from "@/domain/factory";

/** What waits for the owner, for the factory badge and Needs me. */
export async function GET() {
  return Response.json(await getNeedsMe());
}
