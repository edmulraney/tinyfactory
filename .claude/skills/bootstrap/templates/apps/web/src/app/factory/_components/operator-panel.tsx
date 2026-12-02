"use client";

import { useSuspenseQuery } from "@tanstack/react-query";

import { Button } from "@/components/ui/button";
import { Sheet, SheetContent, SheetTitle, SheetTrigger } from "@/components/ui/sheet";

import { conversationQuery } from "./conversation-query";
import { OperatorChat } from "./operator-chat";

/**
 * The operator, beside every factory page: a panel on the right of a wide screen, and on a phone a button that opens
 * it as a sheet. There is none for a visitor the console does not serve, or where the Claude API cannot be called.
 */
export function OperatorPanel() {
  const { data } = useSuspenseQuery(conversationQuery);
  if (data.status === "signed out" || data.status === "not found") return null;
  return (
    <>
      <aside aria-label="Operator" className="sticky top-0 hidden h-screen w-80 shrink-0 flex-col border-l bg-card sm:flex">
        <OperatorChat title={<h2 className="font-heading text-base font-medium">Operator</h2>} />
      </aside>
      <div className="fixed right-4 bottom-4 sm:hidden">
        <Sheet>
          <SheetTrigger render={<Button />}>Ask the operator</SheetTrigger>
          <SheetContent>
            <OperatorChat title={<SheetTitle>Operator</SheetTitle>} />
          </SheetContent>
        </Sheet>
      </div>
    </>
  );
}
