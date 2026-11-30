import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { recordUsage } from "@/domain/usage";

import { joinWaitlist } from "./index";
import { insertEntry } from "./repository";

vi.mock("./repository", () => ({ insertEntry: vi.fn() }));
vi.mock("@/domain/usage", () => ({ recordUsage: vi.fn() }));

describe("joinWaitlist", () => {
  beforeEach(() => {
    vi.mocked(insertEntry).mockResolvedValue(true);
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.mocked(insertEntry).mockReset();
    vi.mocked(recordUsage).mockReset();
  });

  it("saves the address in lower case and without the spaces around it, and records that a visitor joined without their address", async () => {
    expect(await joinWaitlist("  Ada@Example.COM ")).toEqual({ status: "joined" });
    expect(insertEntry).toHaveBeenCalledExactlyOnceWith("ada@example.com");
    expect(recordUsage).toHaveBeenCalledExactlyOnceWith("waitlist joined");
  });

  it("returns joined for an address already on the list, and records nothing", async () => {
    vi.mocked(insertEntry).mockResolvedValue(false);
    expect(await joinWaitlist("ada@example.com")).toEqual({ status: "joined" });
    expect(recordUsage).not.toHaveBeenCalled();
  });

  it.each([
    ["nothing", undefined],
    ["a file", new Blob()],
    ["an empty field", ""],
    ["no @", "ada.example.com"],
    ["no dot after the @", "ada@example"],
    ["a space inside", "ada lovelace@example.com"],
    ["more than 254 characters", `${"a".repeat(243)}@example.com`],
  ])("rejects %s and saves nothing", async (_, input) => {
    expect(await joinWaitlist(input)).toEqual({ status: "invalid email" });
    expect(insertEntry).not.toHaveBeenCalled();
    expect(recordUsage).not.toHaveBeenCalled();
  });

  it("returns unavailable when the database cannot be reached, and logs the error", async () => {
    vi.mocked(insertEntry).mockRejectedValueOnce(new Error("connect ECONNREFUSED"));
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    expect(await joinWaitlist("ada@example.com")).toEqual({ status: "unavailable" });
    expect(log).toHaveBeenCalledOnce();
    expect(recordUsage).not.toHaveBeenCalled();
  });
});
