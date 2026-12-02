import { ExternalLinkIcon } from "lucide-react";
import { useRouter } from "next/navigation";
import { useId } from "react";

import { ItemActions } from "@/app/factory/_components/item-actions";
import { buttonVariants } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardFooter, CardHeader } from "@/components/ui/card";
import type { ItemDetail as Detail } from "@/domain/factory";

type ItemDetailProps = { item: Detail; name: string };

/** An item's summary, its link to GitHub and the actions its type takes; for a product pull request, its preview and the acceptance tests it adds. */
export function ItemDetail({ item, name }: ItemDetailProps) {
  const { title, summary, url, product } = item;
  const router = useRouter();
  const summaryHeading = useId();
  const testsHeading = useId();
  const files = product?.acceptanceTests ?? [];
  const count = files.reduce((sum, file) => sum + file.titles.length, 0);
  return (
    <Card>
      <CardHeader>
        <h1 className="text-2xl font-semibold tracking-tight">{title}</h1>
        <CardDescription>{name}</CardDescription>
      </CardHeader>
      <CardContent>
        <div className="flex flex-wrap gap-2">
          {product?.preview && (
            <a href={product.preview} target="_blank" rel="noreferrer" className={buttonVariants()}>
              Preview
              <ExternalLinkIcon data-icon="inline-end" aria-hidden />
            </a>
          )}
          <a href={url} target="_blank" rel="noreferrer" className={buttonVariants({ variant: product?.preview ? "outline" : "default" })}>
            Open on GitHub
            <ExternalLinkIcon data-icon="inline-end" aria-hidden />
          </a>
        </div>
      </CardContent>
      <CardContent>
        <div className="flex flex-col gap-6">
          <section aria-labelledby={summaryHeading} className="flex flex-col gap-2">
            <h2 id={summaryHeading} className="font-semibold">
              Summary
            </h2>
            {summary.map((paragraph) => (
              <p key={paragraph} className="max-w-prose">
                {paragraph}
              </p>
            ))}
          </section>
          {count > 0 && (
            <section aria-labelledby={testsHeading} className="flex flex-col gap-2">
              <h2 id={testsHeading} className="flex items-baseline gap-2 font-semibold">
                Acceptance tests
                <span className="text-sm font-normal text-muted-foreground tabular-nums">{count}</span>
              </h2>
              {files.map((file) => (
                <div key={file.path} className="flex flex-col gap-1">
                  <p className="font-mono text-xs break-all text-muted-foreground">{file.path}</p>
                  <ul className="flex max-w-prose flex-col divide-y">
                    {file.titles.map((title) => (
                      <li key={title} className="py-2">
                        {title}
                      </li>
                    ))}
                  </ul>
                </div>
              ))}
            </section>
          )}
        </div>
      </CardContent>
      <CardFooter>
        {/* Once acted on, the item no longer waits, and has no detail (.tinyfactory/decisions.md D935b). */}
        <ItemActions item={item} onDone={() => router.push("/factory")} />
      </CardFooter>
    </Card>
  );
}
