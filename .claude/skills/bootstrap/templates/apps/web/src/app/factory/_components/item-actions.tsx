"use client";

import { useQueryClient } from "@tanstack/react-query";
import { useId, useRef, useState } from "react";

import { needsMeQuery } from "@/app/_components/needs-me-query";
import { actOnItem } from "@/app/factory/actions";
import { ErrorMessage } from "./error-message";
import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import type { Action, Item } from "@/domain/factory";

type ItemActionsProps = {
  item: Item;
  /** Runs once the action is done and Needs me has read GitHub again. */
  onDone?: () => void;
};

const FAILURES = {
  refused: "GitHub refused this action.",
  unreachable: "GitHub could not be reached.",
  // The text box stays open, so the owner can copy what they wrote before signing in again.
  "signed out": "Your sign-in expired. Sign in again to make this action.",
};

/** The actions an item's type takes, each of which GitHub does in the owner's name. */
export function ItemActions({ item: { number, actions }, onDone }: ItemActionsProps) {
  const queryClient = useQueryClient();
  const textId = useId();
  const [writing, setWriting] = useState<"request a change" | "comment" | null>(null);
  const [text, setText] = useState("");
  const [sending, setSending] = useState(false);
  const [failure, setFailure] = useState<keyof typeof FAILURES | null>(null);
  const cancelled = useRef(false);

  // Takes the button that opened the text box (a type has one at most): Cancel moves focus back to it.
  function opener(button: HTMLButtonElement | null) {
    if (button && cancelled.current) button.focus();
    cancelled.current = false;
  }

  async function send(action: Action) {
    setSending(true);
    setFailure(null);
    const answer = await actOnItem(number, action).catch(() => ({ status: "unreachable" as const }));
    if (answer.status === "refused" || answer.status === "unreachable" || answer.status === "signed out") {
      setFailure(answer.status);
      setSending(false);
      return;
    }
    // Done, or the item no longer waits for this action: either way GitHub, read again, says so.
    close();
    await queryClient.invalidateQueries({ queryKey: needsMeQuery.queryKey });
    setSending(false);
    onDone?.();
  }

  function close() {
    setWriting(null);
    setText("");
    setFailure(null);
  }

  return (
    <div className="flex w-full flex-col gap-3">
      {writing ? (
        <form
          className="flex flex-col gap-2"
          onSubmit={(event) => {
            event.preventDefault();
            void send({ kind: writing, text });
          }}
        >
          <Label htmlFor={textId}>{writing === "comment" ? "Comment" : "What to change"}</Label>
          {/* The owner pressed the button that opens this box to write in it. */}
          <Textarea id={textId} autoFocus value={text} onChange={(event) => setText(event.target.value)} />
          <div className="flex flex-wrap gap-2">
            <Button type="submit" variant="secondary" disabled={sending || text.trim() === ""}>
              Send
            </Button>
            <Button
              type="button"
              variant="outline"
              disabled={sending}
              onClick={() => {
                cancelled.current = true;
                close();
              }}
            >
              Cancel
            </Button>
          </div>
        </form>
      ) : (
        <div className="flex flex-wrap gap-2">
          {actions.includes("approve") && (
            <Button type="button" variant="outline" disabled={sending} onClick={() => void send({ kind: "approve" })}>
              Approve
            </Button>
          )}
          {actions.includes("request a change") && (
            <Button type="button" variant="outline" disabled={sending} ref={opener} onClick={() => setWriting("request a change")}>
              Request a change
            </Button>
          )}
          {actions.includes("comment") && (
            <Button type="button" variant="outline" disabled={sending} ref={opener} onClick={() => setWriting("comment")}>
              Comment
            </Button>
          )}
          {actions.includes("reject") && (
            <Button type="button" variant="outline" disabled={sending} onClick={() => void send({ kind: "reject" })}>
              Reject
            </Button>
          )}
        </div>
      )}
      {failure && <ErrorMessage>{FAILURES[failure]}</ErrorMessage>}
    </div>
  );
}
