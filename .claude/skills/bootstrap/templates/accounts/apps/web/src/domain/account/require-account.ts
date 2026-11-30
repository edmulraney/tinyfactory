import { redirect } from "next/navigation";
import { cache } from "react";

import { getAccount } from "./get-account";
import { SIGN_IN_PATH } from "./neon-auth";
import type { Account } from "./types";

export const requireAccount = cache(async (): Promise<Account> => {
  const account = await getAccount();
  if (!account) redirect(SIGN_IN_PATH);
  return account;
});
