import { redirect } from "next/navigation";
import type { NextRequest } from "next/server";

import { finishSignInLink, SIGN_IN_PATH } from "@/domain/account";

// A signed-in visitor lands on the sign-in page, which says who they are; a product with a page for signed-in people sends them there.
export async function GET(request: NextRequest) {
  const signedIn = await finishSignInLink(request.nextUrl);
  redirect(signedIn ? SIGN_IN_PATH : `${SIGN_IN_PATH}?link=expired`);
}
