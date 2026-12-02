import { useQuery } from "@tanstack/react-query";

import { needsMeQuery } from "@/app/_components/needs-me-query";

/** For the subnav of a factory page that is not Needs me: how many items wait, read in the browser, or `null` until known. */
export function useWaiting(): number | null {
  const { data } = useQuery(needsMeQuery);
  return data?.status === "ok" ? data.items.length : null;
}
