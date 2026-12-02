import { redirect } from "next/navigation";
import type { NextRequest } from "next/server";

import { finishSignIn } from "@/domain/factory";

/** Where GitHub returns the owner after sign-in, the one address the console's app keeps (.tinyfactory/decisions.md S935d). */
export async function GET(request: NextRequest) {
  const { searchParams } = request.nextUrl;
  // A sign-in that failed lands on Needs me too, which offers sign-in again.
  await finishSignIn(searchParams.get("code"), searchParams.get("state"));
  redirect("/factory");
}
