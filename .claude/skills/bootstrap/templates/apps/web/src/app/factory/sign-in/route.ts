import { redirect } from "next/navigation";

import { startSignIn } from "@/domain/factory";

/** Sends the owner to GitHub to sign in to the console. A route, because the sign-in's state is kept in a cookie. */
export async function GET() {
  redirect(await startSignIn());
}
