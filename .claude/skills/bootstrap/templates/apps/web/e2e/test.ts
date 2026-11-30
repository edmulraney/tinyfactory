import AxeBuilder from "@axe-core/playwright";
import { expect, test as base } from "@playwright/test";

// Import `test` and `expect` from here, not from @playwright/test. The fixture is automatic, so every
// screen a test opens is checked without anyone remembering to (decisions D6).
export const test = base.extend<{ screenChecks: void }>({
  screenChecks: [
    async ({ page }, use, testInfo) => {
      await use();
      if (!page.url().startsWith("http")) return; // the test never opened a page
      // Playwright screenshots every test, a blank page included. This marks the ones
      // factory/scripts/post-screenshots.sh shows on the pull request (decisions P21).
      testInfo.annotations.push({ type: "opened-a-page" });
      if (testInfo.status !== testInfo.expectedStatus) return; // already failing for another reason
      const { scrollWidth, clientWidth } = await page.evaluate(() => ({
        scrollWidth: document.documentElement.scrollWidth,
        clientWidth: document.documentElement.clientWidth,
      }));
      expect(scrollWidth, `${page.url()} scrolls sideways: it is ${scrollWidth}px wide on a screen ${clientWidth}px wide`).toBeLessThanOrEqual(clientWidth);
      const { violations } = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa"]).analyze();
      const problems = violations
        .filter((violation) => violation.impact === "serious" || violation.impact === "critical")
        .map((violation) => `${violation.id}: ${violation.help} (${violation.nodes.length} element${violation.nodes.length === 1 ? "" : "s"})`);
      expect(problems, `accessibility problems on ${page.url()}`).toEqual([]);
    },
    { auto: true },
  ],
});

export { expect };
