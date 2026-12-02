"use client";

import { useSuspenseQuery } from "@tanstack/react-query";
import { notFound } from "next/navigation";

import { needsMeQuery } from "@/app/_components/needs-me-query";

import { ConsoleSignIn } from "./console-sign-in";
import { FactoryFrame } from "./factory-frame";
import { GitHubUnreachable } from "./github-unreachable";
import { ItemGroup } from "./item-group";

/** Needs me: a card for each item that waits for the owner, by its type. */
export function NeedsMe() {
  const { data, refetch } = useSuspenseQuery(needsMeQuery);

  if (data.status === "signed out") return <ConsoleSignIn />;
  if (data.status === "not found") notFound();
  if (data.status === "unreachable") {
    return (
      <FactoryFrame page="Needs me" waiting={null}>
        <h1 className="text-3xl font-semibold tracking-tight">Needs me</h1>
        <GitHubUnreachable onRetry={() => void refetch()} />
      </FactoryFrame>
    );
  }
  const { items } = data;
  return (
    <FactoryFrame page="Needs me" waiting={items.length}>
      <h1 className="text-3xl font-semibold tracking-tight">Needs me</h1>
      {items.length === 0 ? (
        <p className="text-muted-foreground">Nothing needs you.</p>
      ) : (
        <div className="flex flex-col gap-10">
          <ItemGroup title="Pull requests" items={items.filter((item) => item.kind === "pull request")} />
          <ItemGroup title="Ideas" items={items.filter((item) => item.kind === "idea")} />
          <ItemGroup title="Flagged tickets" items={items.filter((item) => item.kind === "flagged ticket")} />
          <ItemGroup title="Retro proposals" items={items.filter((item) => item.kind === "retro proposal")} />
        </div>
      )}
    </FactoryFrame>
  );
}
