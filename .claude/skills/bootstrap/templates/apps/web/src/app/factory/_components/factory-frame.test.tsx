// @vitest-environment happy-dom
import { render, screen, within } from "@testing-library/react";
import { expect, test } from "vitest";

import { FactoryFrame } from "./factory-frame";

test("every factory page's subnav holds Needs me, In progress and Cost and time", () => {
  for (const page of ["Needs me", "In progress", "Cost and time"] as const) {
    const { unmount } = render(
      <FactoryFrame page={page} waiting={null}>
        <p>The page</p>
      </FactoryFrame>,
    );
    const links = within(screen.getByRole("navigation", { name: "Factory" })).getAllByRole("link");
    expect(links.map((link) => [link.textContent, link.getAttribute("href")])).toEqual([
      ["Needs me", "/factory"],
      ["In progress", "/factory/in-progress"],
      ["Cost and time", "/factory/cost"],
    ]);
    expect(within(screen.getByRole("navigation", { name: "Factory" })).getByRole("link", { current: "page" }).textContent).toBe(page);
    unmount();
  }
});
