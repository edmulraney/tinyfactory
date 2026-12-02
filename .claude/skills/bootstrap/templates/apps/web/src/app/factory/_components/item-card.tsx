import Link from "next/link";
import { useId } from "react";

import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from "@/components/ui/card";
import type { Item } from "@/domain/factory";

import { ItemActions } from "./item-actions";

type ItemCardProps = { item: Item };

/** An item that waits, which opens its detail, with the actions its type takes. */
export function ItemCard({ item }: ItemCardProps) {
  const { number, title, summary } = item;
  const heading = useId();
  return (
    <article aria-labelledby={heading}>
      <Card>
        <CardHeader>
          <CardTitle>
            <h3 id={heading}>
              <Link href={`/factory/${number}`} className="hover:underline hover:underline-offset-4">
                {title}
              </Link>
            </h3>
          </CardTitle>
          <CardDescription>#{number}</CardDescription>
        </CardHeader>
        {summary[0] && (
          <CardContent>
            <p className="max-w-prose">{summary[0]}</p>
          </CardContent>
        )}
        <CardFooter>
          <ItemActions item={item} />
        </CardFooter>
      </Card>
    </article>
  );
}
