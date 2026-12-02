import { getItem } from "@/domain/factory";

/** An item that waits for the owner, for its detail page. */
export async function GET(_request: Request, { params }: RouteContext<"/api/factory/items/[number]">) {
  return Response.json(await getItem(Number((await params).number)));
}
