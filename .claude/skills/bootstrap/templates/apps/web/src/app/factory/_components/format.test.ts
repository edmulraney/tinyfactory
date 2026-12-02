import { expect, test } from "vitest";

import { duration, usd } from "./format";

test("a span of time shows its two largest units, and money its cents", () => {
  expect([59, 600, 3_660, 10_260, 97_380, 190_800].map(duration)).toEqual(["0m", "10m", "1h 1m", "2h 51m", "1d 3h", "2d 5h"]);
  expect([0, 9.844, 1204.5].map(usd)).toEqual(["$0.00", "$9.84", "$1,204.50"]);
});
