"use client";

import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useSyncExternalStore } from "react";

import { needsMeQuery } from "./needs-me-query";

// Whether Cmd+. (Ctrl+. off a Mac) has shown the badge in this browser (.tinyfactory/decisions.md D935d).
const KEY = "factory-badge";
const listeners = new Set<() => void>();
// The choice when the browser refuses storage, which then lasts only as long as the page.
let shownWithoutStorage = false;

function isShown() {
  try {
    return localStorage.getItem(KEY) === "shown";
  } catch {
    return shownWithoutStorage;
  }
}

function toggleShown() {
  shownWithoutStorage = !isShown();
  try {
    if (shownWithoutStorage) localStorage.setItem(KEY, "shown");
    else localStorage.removeItem(KEY);
  } catch {
    // The browser refuses storage: `isShown` answers `shownWithoutStorage` instead.
  }
  for (const listener of listeners) listener();
}

function subscribe(onChange: () => void) {
  listeners.add(onChange);
  return () => listeners.delete(onChange);
}

/**
 * On every page but the factory's: for the owner signed in to the console, "TF" with the count of
 * what waits for them, which opens Needs me; for anyone else, "TF" alone once Cmd+. or Ctrl+. has shown
 * it, which opens the console's sign-in. A factory page's subnav shows the count instead.
 */
export function FactoryBadge() {
  const onFactoryPage = usePathname().startsWith("/factory");
  // Read in the browser alone, so no page waits on GitHub for it (.tinyfactory/decisions.md D935e).
  const { data } = useQuery({ ...needsMeQuery, enabled: !onFactoryPage });
  const shown = useSyncExternalStore(subscribe, isShown, () => false);

  useEffect(() => {
    if (onFactoryPage) return;
    const onKeyDown = (event: KeyboardEvent) => {
      // A held key repeats, which would show and hide the badge in turn.
      // Cmd on a Mac and Ctrl elsewhere. Shift is not tested: some keyboard layouts need it to type a full stop.
      if ((event.metaKey || event.ctrlKey) && !event.altKey && event.key === "." && !event.repeat) toggleShown();
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [onFactoryPage]);

  if (onFactoryPage || (data?.status !== "ok" && !shown)) return null;

  const waiting = data?.status === "ok" ? data.items.length : 0;
  const label = waiting === 0 ? "Factory" : `Factory, ${waiting} ${waiting === 1 ? "needs" : "need"} you`;
  return (
    <Link
      href="/factory"
      aria-label={label}
      className="fixed bottom-4 left-4 flex size-10 items-center justify-center rounded-full bg-primary text-xs font-semibold tracking-wide text-primary-foreground ring-2 ring-card"
    >
      TF
      {waiting > 0 && (
        <span className="absolute -top-1.5 -right-1.5 flex h-5 min-w-5 items-center justify-center rounded-full bg-card px-1 text-xs font-semibold text-foreground tabular-nums ring-1 ring-foreground/10">
          {waiting}
        </span>
      )}
    </Link>
  );
}
