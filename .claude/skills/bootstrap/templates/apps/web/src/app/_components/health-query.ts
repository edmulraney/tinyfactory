import { queryOptions } from "@tanstack/react-query";

import type { Health } from "@/domain/health";

export const healthQuery = queryOptions({
  queryKey: ["health"],
  queryFn: async (): Promise<Health> => {
    const response = await fetch("/api/health");
    if (!response.ok) throw new Error(`The health route responded with ${response.status}`);
    return (await response.json()) as Health;
  },
});
