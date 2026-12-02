import Link from "next/link";
import type { ReactNode } from "react";

import { Badge } from "@/components/ui/badge";
import { Breadcrumb, BreadcrumbItem, BreadcrumbLink, BreadcrumbList, BreadcrumbPage, BreadcrumbSeparator } from "@/components/ui/breadcrumb";

type FactoryFrameProps = {
  /** The subnav's page this page is, or sits under. */
  page: "Needs me" | "In progress" | "Cost and time";
  /** How many items wait for the owner, or `null` when GitHub could not say. */
  waiting: number | null;
  /** The item a detail page shows, as its breadcrumb names it. */
  item?: string;
  children: ReactNode;
};

/** What every factory page shows the owner: the subnav, and a breadcrumb from Factory to the page. */
export function FactoryFrame({ page, waiting, item, children }: FactoryFrameProps) {
  const current = (name: FactoryFrameProps["page"]) => (name === page && !item ? "page" : undefined);
  const style = (name: FactoryFrameProps["page"]) =>
    name === page ? "inline-flex items-center gap-1.5 font-medium" : "inline-flex items-center gap-1.5 text-muted-foreground hover:text-foreground";
  return (
    <div className="flex flex-1 flex-col">
      <nav aria-label="Factory" className="border-b">
        <div className="mx-auto flex w-full max-w-5xl flex-wrap items-center gap-x-6 gap-y-2 px-6 py-3 text-sm">
          <Link href="/factory" aria-current={current("Needs me")} className={style("Needs me")}>
            <span>Needs me</span>
            {waiting ? <Badge variant="secondary">{waiting}</Badge> : null}
          </Link>
          <Link href="/factory/in-progress" aria-current={current("In progress")} className={style("In progress")}>
            In progress
          </Link>
          <Link href="/factory/cost" aria-current={current("Cost and time")} className={style("Cost and time")}>
            Cost and time
          </Link>
        </div>
      </nav>
      <main className="mx-auto flex w-full max-w-3xl flex-1 flex-col gap-6 px-6 pt-10 pb-16">
        <Breadcrumb>
          <BreadcrumbList>
            <BreadcrumbItem>
              <BreadcrumbLink render={<Link href="/factory" />}>Factory</BreadcrumbLink>
            </BreadcrumbItem>
            <BreadcrumbSeparator />
            <BreadcrumbItem>{item ? <BreadcrumbLink render={<Link href="/factory" />}>{page}</BreadcrumbLink> : <BreadcrumbPage>{page}</BreadcrumbPage>}</BreadcrumbItem>
            {item && <BreadcrumbSeparator />}
            {item && (
              <BreadcrumbItem>
                <BreadcrumbPage>{item}</BreadcrumbPage>
              </BreadcrumbItem>
            )}
          </BreadcrumbList>
        </Breadcrumb>
        {children}
      </main>
    </div>
  );
}
