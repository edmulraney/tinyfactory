import type { NextRequest } from "next/server";

import { authenticateRequest } from "@/domain/account";

export function proxy(request: NextRequest) {
  return authenticateRequest(request);
}

// Every page that needs an account is listed here (ARCHITECTURE.md, "Accounts"). Next.js runs a proxy with an empty
// matcher on no request, which it does not document, so scaffold.yml checks it on the Next.js each scaffold installs.
// Vercel's builder makes one route for each matcher.
export const config = { matcher: [] };
