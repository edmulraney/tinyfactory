/**
 * A stand-in for the Claude API, for the tests and previews, which hold no key: the SDK sends its requests here in
 * place of Anthropic's servers, outside production with no ANTHROPIC_API_KEY (ARCHITECTURE.md, "Factory console").
 * It streams its answer as the API does, a few words at a time. To a message that starts "File a ticket: " it files
 * that ticket with the tool, then says what GitHub answered; to any other it answers in words alone.
 */
type ModelRequest = { messages: { role: string; content: string | { type: string; content?: unknown; text?: string }[] }[] };
type Block = { type: "text"; text: string } | { type: "tool_use"; name: string; input: object };

const FILE_A_TICKET = "File a ticket: ";
// Long enough between parts of an answer for a person, or a test, to see it arrive.
const PART_MS = 120;
const STAND_IN_ANSWER = "This answer comes from the stand-in for the model, a few words at a time, as the Claude API streams one.";

export async function standInModel(_url: string | URL | Request, init?: RequestInit): Promise<Response> {
  const { messages } = JSON.parse(String(init?.body)) as ModelRequest;
  const last = messages.at(-1)?.content;
  const block = typeof last === "string" ? asked(last) : told(last ?? []);
  return new Response(stream(block), { headers: { "content-type": "text/event-stream" } });
}

function asked(text: string): Block {
  if (!text.startsWith(FILE_A_TICKET)) return { type: "text", text: STAND_IN_ANSWER };
  const title = text.slice(FILE_A_TICKET.length).trim();
  return { type: "tool_use", name: "file_ticket", input: { type: "tweak", title, body: `## Change\n${title}.` } };
}

// After the tool ran, the stand-in says what it answered.
function told(content: { type: string; content?: unknown }[]): Block {
  const result = content.find((block) => block.type === "tool_result")?.content;
  const filed = typeof result === "string" && result.startsWith("{") ? (JSON.parse(result) as { number?: number; url?: string }) : {};
  return { type: "text", text: filed.number ? `Filed #${filed.number}: ${filed.url}` : `The tool did not file the ticket: ${String(result)}` };
}

function stream(block: Block): ReadableStream<Uint8Array> {
  const usage = { input_tokens: 1_200, output_tokens: 1, cache_read_input_tokens: 4_000, cache_creation_input_tokens: 0 };
  const message = { id: "msg_stand_in", type: "message", role: "assistant", model: "claude-opus-5-5", content: [], stop_reason: null, stop_sequence: null, usage };
  const parts =
    block.type === "text"
      ? block.text.split(/(?<=\s)/).reduce<string[]>((all, word, i) => (i % 4 === 0 ? [...all, word] : [...all.slice(0, -1), all.at(-1) + word]), [])
      : [JSON.stringify(block.input)];
  const start = block.type === "text" ? { type: "text", text: "" } : { type: "tool_use", id: "toolu_stand_in", name: block.name, input: {} };
  const delta = (part: string) => (block.type === "text" ? { type: "text_delta", text: part } : { type: "input_json_delta", partial_json: part });
  const events = [
    { type: "message_start", message },
    { type: "content_block_start", index: 0, content_block: start },
    ...parts.map((part) => ({ type: "content_block_delta", index: 0, delta: delta(part) })),
    { type: "content_block_stop", index: 0 },
    { type: "message_delta", delta: { stop_reason: block.type === "text" ? "end_turn" : "tool_use", stop_sequence: null }, usage: { output_tokens: 40 } },
    { type: "message_stop" },
  ];
  const encoder = new TextEncoder();
  return new ReadableStream({
    async start(controller) {
      for (const event of events) {
        controller.enqueue(encoder.encode(`event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`));
        if (event.type === "content_block_delta") await new Promise((resolve) => setTimeout(resolve, PART_MS));
      }
      controller.close();
    },
  });
}
