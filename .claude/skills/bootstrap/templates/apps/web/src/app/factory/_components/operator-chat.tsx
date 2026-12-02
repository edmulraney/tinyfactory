"use client";

import { useQueryClient, useSuspenseQuery } from "@tanstack/react-query";
import { type ReactNode, useId, useState } from "react";

import { endConversation } from "@/app/factory/actions";
import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import type { ConversationMessage, OperatorEvent } from "@/domain/factory";

import { conversationQuery } from "./conversation-query";
import { ErrorMessage } from "./error-message";
import { GitHubUnreachable } from "./github-unreachable";
import { OperatorMessage } from "./operator-message";

type OperatorChatProps = { title: ReactNode };

/** A message sent from this page, and its answer as it streams, shown until the conversation read from GitHub holds them. */
type Sent = { owner: string; reply: ConversationMessage; answering: boolean; after: number };

// Why the route answered no stream, by its status.
const REFUSALS: Record<number, string> = {
  401: "Your sign-in expired. Sign in again to send it.",
  404: "The operator is not available here.",
  502: "GitHub could not be reached, so the message was not sent.",
};

/** The conversation with the operator: its messages, the answer as it is written, and a box to write the next. */
export function OperatorChat({ title }: OperatorChatProps) {
  const queryClient = useQueryClient();
  const { data, refetch } = useSuspenseQuery(conversationQuery);
  const textId = useId();
  const [text, setText] = useState("");
  const [sent, setSent] = useState<Sent | null>(null);
  const [ending, setEnding] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);

  if (data.status !== "ok") {
    return (
      <div className="flex flex-col gap-4 p-4">
        {title}
        <GitHubUnreachable onRetry={() => void refetch()} />
      </div>
    );
  }

  // GitHub holds the message once the conversation has one more, and the reply once it has two more.
  const messages: ConversationMessage[] = [
    ...data.messages,
    ...(sent && data.messages.length <= sent.after ? [{ from: "owner" as const, text: sent.owner, actions: [], error: null }] : []),
    ...(sent && data.messages.length <= sent.after + 1 ? [sent.reply] : []),
  ];
  const answering = sent?.answering ?? false;

  const send = async () => {
    const owner = text.trim();
    let reply: ConversationMessage = { from: "operator", text: "", actions: [], error: null };
    const show = (answering: boolean) => setSent({ owner, reply, answering, after: data.messages.length });
    setText("");
    setFailure(null);
    show(true);
    const response = await fetch("/api/factory/conversation", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ text: owner }) }).catch(() => null);
    if (!response?.ok || !response.body) {
      setSent(null);
      setText(owner);
      setFailure(response ? (REFUSALS[response.status] ?? "The console could not send the message.") : "The console could not be reached.");
      return;
    }
    const apply = (event: OperatorEvent) => {
      if (event.type === "text") reply = { ...reply, text: reply.text + event.text };
      if (event.type === "action") reply = { ...reply, actions: [...reply.actions, event.text] };
      if (event.type === "error") reply = { ...reply, error: event.text };
      show(true);
    };
    const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
    let partial = "";
    try {
      for (let read = await reader.read(); !read.done; read = await reader.read()) {
        const lines = (partial + read.value).split("\n");
        partial = lines.pop() ?? "";
        for (const line of lines) if (line) apply(JSON.parse(line) as OperatorEvent);
      }
    } catch {
      reply = { ...reply, error: reply.error ?? "The answer was cut off." };
    }
    show(false);
    await queryClient.invalidateQueries({ queryKey: conversationQuery.queryKey });
  };

  async function startOver() {
    setEnding(true);
    setFailure(null);
    const answer = await endConversation().catch(() => ({ status: "unreachable" as const }));
    if (answer.status === "done") setSent(null);
    else setFailure(answer.status === "signed out" ? REFUSALS[401] : "GitHub did not close the conversation.");
    await queryClient.invalidateQueries({ queryKey: conversationQuery.queryKey });
    setEnding(false);
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div className="flex flex-col gap-1 p-4 pb-2">
        {title}
        {data.url && (
          <a href={data.url} className="text-xs text-muted-foreground hover:text-foreground hover:underline hover:underline-offset-4">
            Open on GitHub
          </a>
        )}
      </div>
      <div className="flex min-h-0 flex-1 flex-col-reverse overflow-y-auto px-4">
        {messages.length === 0 ? (
          <p className="py-2 text-sm text-muted-foreground">No messages yet.</p>
        ) : (
          <ol aria-label="Conversation" className="flex flex-col gap-5 py-2">
            {messages.map((message, i) => (
              <OperatorMessage key={i} message={message} />
            ))}
          </ol>
        )}
      </div>
      <form
        className="flex flex-col gap-2 border-t p-4"
        onSubmit={(event) => {
          event.preventDefault();
          // Enter submits the form whether or not Send is enabled.
          if (!answering && !ending && text.trim() !== "") void send();
        }}
      >
        <p aria-live="polite" className="text-xs text-muted-foreground">
          {answering ? "The operator is answering" : ""}
        </p>
        <Label htmlFor={textId}>Message</Label>
        <Textarea
          id={textId}
          value={text}
          onChange={(event) => setText(event.target.value)}
          onKeyDown={(event) => {
            // Enter sends, as in a chat; Shift+Enter starts a new line.
            if (event.key === "Enter" && !event.shiftKey && !event.nativeEvent.isComposing) {
              event.preventDefault();
              event.currentTarget.form?.requestSubmit();
            }
          }}
        />
        {failure && <ErrorMessage>{failure}</ErrorMessage>}
        <div className="flex flex-wrap gap-2">
          <Button type="submit" variant="secondary" disabled={answering || ending || text.trim() === ""}>
            Send
          </Button>
          {data.number !== null && (
            <Button type="button" variant="outline" disabled={answering || ending} onClick={() => void startOver()}>
              New conversation
            </Button>
          )}
        </div>
      </form>
    </div>
  );
}
