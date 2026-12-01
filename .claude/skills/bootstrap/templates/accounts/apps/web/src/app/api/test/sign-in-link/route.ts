import type { NextRequest } from "next/server";

import { testSignInLink } from "@/domain/account";

/** How an end-to-end test gets a link that signs in as the address it asked a link for; production answers 404. */
export async function POST(request: NextRequest) {
  const link = await testSignInLink(request.nextUrl.searchParams.get("email") ?? "", request.nextUrl.origin);
  return link ? Response.json({ link }, { headers: { "Cache-Control": "no-store" } }) : new Response(null, { status: 404 });
}
