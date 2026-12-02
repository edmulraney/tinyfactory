import { readCostAndTime } from "./cost";
import { AUTHORIZE_URL, exchangeCode } from "./github";
import { readInProgress } from "./in-progress";
import { readNeedsMe } from "./needs-me";
import { readProductChange } from "./product-change";
import { isSignInState, keepToken, newSignInState, readToken } from "./session";
import type { CostAndTime, InProgress, ItemAnswer, NeedsMe } from "./types";

export { actOnItem } from "./act-on-item";
export type {
  AcceptanceTests,
  Action,
  ActionAnswer,
  ActionKind,
  AgentDay,
  CostAndTime,
  InProgress,
  Item,
  ItemAnswer,
  ItemDetail,
  ItemKind,
  MergedTicket,
  NeedsMe,
  ProductChange,
  TicketInProgress,
  WeekUsage,
} from "./types";

/** The address of GitHub's sign-in for the console's app. Call it where a cookie can be set: a route handler. */
export async function startSignIn(): Promise<string> {
  const address = new URL(AUTHORIZE_URL);
  address.searchParams.set("client_id", process.env.CONSOLE_GITHUB_CLIENT_ID ?? "");
  address.searchParams.set("state", await newSignInState());
  return address.href;
}

/** Signs the owner in with the code GitHub returned them with, and answers whether it did. Call it where a cookie can be set. */
export async function finishSignIn(code: string | null, state: string | null): Promise<boolean> {
  if (!(await isSignInState(state)) || !code) return false;
  const granted = await exchangeCode(code);
  return granted ? keepToken(granted.token, granted.expiresInS) : false;
}

export async function getNeedsMe(): Promise<NeedsMe> {
  const token = await readToken();
  return token ? readNeedsMe(token) : { status: "signed out" };
}

export async function getInProgress(): Promise<InProgress> {
  const token = await readToken();
  return token ? readInProgress(token) : { status: "signed out" };
}

export async function getCostAndTime(): Promise<CostAndTime> {
  const token = await readToken();
  return token ? readCostAndTime(token) : { status: "signed out" };
}

/** An item that waits for the owner, with what a product pull request changes. An item that does not wait is not found (.tinyfactory/decisions.md D935b). */
export async function getItem(number: number): Promise<ItemAnswer> {
  const token = await readToken();
  if (!token) return { status: "signed out" };
  const needsMe = await readNeedsMe(token);
  if (needsMe.status !== "ok") return needsMe;
  const item = needsMe.items.find((waiting) => waiting.number === number);
  if (!item) return { status: "not found" };
  const waiting = needsMe.items.length;
  if (item.kind !== "pull request") return { status: "ok", item: { ...item, product: null }, waiting };
  const product = await readProductChange(token, number);
  if (product.status === "refused") return { status: "unreachable" };
  return product.status === "ok" ? { status: "ok", item: { ...item, product: product.body }, waiting } : product;
}
