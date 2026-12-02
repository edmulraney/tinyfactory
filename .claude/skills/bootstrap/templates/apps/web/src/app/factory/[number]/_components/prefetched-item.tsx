import { dehydrate, HydrationBoundary, noop } from "@tanstack/react-query";
import { connection } from "next/server";

import { FactoryRead } from "@/app/factory/_components/factory-read";
import { getItem } from "@/domain/factory";
import { getQueryClient } from "@/lib/query";

import { Item } from "./item";
import { itemQuery } from "./item-query";

type PrefetchedItemProps = { params: Promise<{ number: string }> };

/** Starts reading the item on the server for each visit, and hands the read to `Item` in the browser while it runs. */
export async function PrefetchedItem({ params }: PrefetchedItemProps) {
  await connection();
  // An address that is no number names no item, and is not found.
  const number = Number((await params).number);
  const queryClient = getQueryClient();
  // Not awaited, as in PrefetchedNeedsMe.
  void queryClient.query({ ...itemQuery(number), queryFn: () => getItem(number) }).catch(noop);
  return (
    <HydrationBoundary state={dehydrate(queryClient)}>
      <FactoryRead page="Needs me">
        <Item number={number} />
      </FactoryRead>
    </HydrationBoundary>
  );
}
