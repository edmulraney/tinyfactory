import { getConversation, type OperatorEvent, sendMessage } from "@/domain/factory";

/** The owner's open conversation with the operator, for the panel. */
export async function GET() {
  return Response.json(await getConversation());
}

const STATUS = { "signed out": 401, "not found": 404, unreachable: 502, refused: 400 } as const;

/** Sends the owner's message, and streams the operator's answer as it is written: a line of JSON for each event. */
export async function POST(request: Request) {
  // A body that is not JSON holds no message, which the module refuses.
  const { text } = (await request.json().catch(() => ({}))) as { text?: unknown };
  const answer = await sendMessage(text);
  if (answer.status !== "answering") return Response.json(answer, { status: STATUS[answer.status] });
  const encoder = new TextEncoder();
  const lines = new TransformStream<OperatorEvent, Uint8Array>({ transform: (event, controller) => controller.enqueue(encoder.encode(`${JSON.stringify(event)}\n`)) });
  return new Response(answer.events.pipeThrough(lines), { headers: { "Content-Type": "application/x-ndjson", "Cache-Control": "no-store" } });
}
