import type { NextRequest } from "next/server";

import { authenticateRequest } from "@/domain/account";

export function proxy(request: NextRequest) {
  return authenticateRequest(request);
}

// Every page that needs an account is listed here (ARCHITECTURE.md, "Accounts").
export const config = { matcher: [] };
