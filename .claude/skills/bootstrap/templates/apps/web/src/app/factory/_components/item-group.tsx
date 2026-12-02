import { useId } from "react";

import type { Item } from "@/domain/factory";

import { ItemCard } from "./item-card";

type ItemGroupProps = { title: string; items: Item[] };

/** The items of one type that wait, under a heading naming the type. */
export function ItemGroup({ title, items }: ItemGroupProps) {
  const heading = useId();
  if (items.length === 0) return null;
  return (
    <section aria-labelledby={heading} className="flex flex-col gap-3">
      <h2 id={heading} className="flex items-baseline gap-2 text-lg font-semibold tracking-tight">
        {title}
        <span className="text-sm font-normal text-muted-foreground tabular-nums">{items.length}</span>
      </h2>
      {items.map((item) => (
        <ItemCard key={item.number} item={item} />
      ))}
    </section>
  );
}
