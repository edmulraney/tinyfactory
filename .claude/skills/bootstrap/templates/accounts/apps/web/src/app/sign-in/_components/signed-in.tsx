import { Button } from "@/components/ui/button";
import { getAccount } from "@/domain/account";

import { signOutOfAccount } from "../actions";

// Reading the session reads the request, so this renders per request inside the page's Suspense boundary.
export async function SignedIn() {
  const account = await getAccount();
  if (!account) return null;
  return (
    <form action={signOutOfAccount} className="flex flex-col gap-3">
      <p>
        You are signed in as <span className="font-medium">{account.email}</span>.
      </p>
      <Button type="submit" variant="outline">
        Sign out
      </Button>
    </form>
  );
}
