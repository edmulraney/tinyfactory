import { askForSignInLink, hasNeonAuth, newEmail, signInByLink, UNREACHABLE } from "../sign-in-link";
import { expect, test } from "../test";

test("AC1: a visitor who opens the sign-in link they asked for is signed in", async ({ page }) => {
  const email = newEmail();
  if (!hasNeonAuth) {
    await askForSignInLink(page, email);
    return expect(page.getByRole("main").getByRole("alert")).toHaveText(UNREACHABLE);
  }

  await signInByLink(page, email);
  await expect(page.getByRole("main")).toContainText(`You are signed in as ${email}.`);
});
