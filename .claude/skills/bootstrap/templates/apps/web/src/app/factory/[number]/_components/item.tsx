"use client";

import { useSuspenseQuery } from "@tanstack/react-query";
import { notFound } from "next/navigation";

import { ConsoleSignIn } from "@/app/factory/_components/console-sign-in";
import { FactoryFrame } from "@/app/factory/_components/factory-frame";
import { GitHubUnreachable } from "@/app/factory/_components/github-unreachable";

import { ItemDetail } from "./item-detail";
import { itemQuery } from "./item-query";

type ItemProps = { number: number };

export function Item({ number }: ItemProps) {
  const { data, refetch } = useSuspenseQuery(itemQuery(number));

  if (data.status === "signed out") return <ConsoleSignIn />;
  if (data.status === "not found") notFound();
  if (data.status === "unreachable") {
    return (
      <FactoryFrame page="Needs me" waiting={null}>
        <GitHubUnreachable onRetry={() => void refetch()} />
      </FactoryFrame>
    );
  }
  const name = `${data.item.kind[0].toUpperCase()}${data.item.kind.slice(1)} #${number}`;
  return (
    <FactoryFrame page="Needs me" waiting={data.waiting} item={name}>
      <ItemDetail item={data.item} name={name} />
    </FactoryFrame>
  );
}
