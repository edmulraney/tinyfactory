"use server";

import * as factory from "@/domain/factory";

export async function actOnItem(number: unknown, action: unknown): Promise<factory.ActionAnswer> {
  return factory.actOnItem(number, action);
}
