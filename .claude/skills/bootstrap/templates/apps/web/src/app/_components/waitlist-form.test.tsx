// @vitest-environment happy-dom
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { expect, it, vi } from "vitest";

import { join } from "../actions";
import { WaitlistForm } from "./waitlist-form";

vi.mock("../actions", () => ({ join: vi.fn() }));

async function leaveAddress(address: string) {
  render(<WaitlistForm />);
  await userEvent.type(screen.getByRole("textbox", { name: "Email" }), address);
  await userEvent.click(screen.getByRole("button", { name: "Tell me when it opens" }));
}

it("asks a visitor who left something that is no email address for one, and keeps the form", async () => {
  vi.mocked(join).mockResolvedValue({ status: "invalid email" });
  await leaveAddress("not an address");
  expect((await screen.findByRole("alert")).textContent).toBe("Enter an email address, such as name@example.com.");
  expect(screen.getByRole("textbox", { name: "Email" })).toBeTruthy();
});

// Rendered after the test above, so it also shows that each test starts with a screen of its own.
it("tells a visitor whose address was saved that they are on the list, in place of the form", async () => {
  vi.mocked(join).mockResolvedValue({ status: "joined" });
  await leaveAddress("ada@example.com");
  expect((await screen.findByRole("status")).textContent).toBe("You are on the list. We will email you when it opens.");
  expect(screen.queryByRole("alert")).toBeNull();
  expect(screen.queryByRole("textbox")).toBeNull();
});
