// @vitest-environment happy-dom
import { Suspense } from "react";
import { expect, it } from "vitest";

import { renderOnServer } from "./index";

async function Greeting({ name }: { name: Promise<string> }) {
  return <p>Hello, {await name}</p>;
}

it("renders a page holding an async Server Component into the document, with what the component awaited", async () => {
  await renderOnServer(
    <main>
      <Suspense fallback={<p>Loading</p>}>
        <Greeting name={new Promise((resolve) => setTimeout(() => resolve("Ada"), 10))} />
      </Suspense>
    </main>,
  );
  expect(document.querySelector("main")?.textContent).toBe("Hello, Ada");
});

it("starts each test with none of an earlier test's page", async () => {
  await renderOnServer(<main>Another page</main>);
  expect(document.querySelectorAll("main")).toHaveLength(1);
  expect(document.body.textContent).not.toContain("Hello, Ada");
});
