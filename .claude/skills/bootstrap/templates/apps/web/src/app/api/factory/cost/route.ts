import { getCostAndTime } from "@/domain/factory";

/** Today's cost and time, for Cost and time. */
export async function GET() {
  return Response.json(await getCostAndTime());
}
