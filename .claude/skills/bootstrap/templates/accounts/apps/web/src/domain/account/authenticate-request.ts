import { type NextRequest, NextResponse } from "next/server";

import { outboundCall } from "@/lib/outbound";

import { neonAuth, SIGN_IN_PATH } from "./neon-auth";

export async function authenticateRequest(request: NextRequest): Promise<NextResponse> {
  const auth = neonAuth();
  if (!auth) return NextResponse.redirect(new URL(SIGN_IN_PATH, request.url));
  // Neon Auth's middleware, because it also renews the session's cookies, which a page cannot set.
  const response = await outboundCall("Neon Auth", auth.middleware({ loginUrl: SIGN_IN_PATH })(request));
  const renewed = new NextResponse(null, { headers: response.headers }).cookies.getAll();
  if (response.headers.has("location") || renewed.length === 0) return response;

  // Neon Auth sends renewed cookies to the browser only, and the page would read the expired ones.
  for (const cookie of renewed) request.cookies.set(cookie.name, cookie.value);
  const next = NextResponse.next({ request: { headers: request.headers } });
  for (const cookie of response.headers.getSetCookie()) next.headers.append("set-cookie", cookie);
  return next;
}
