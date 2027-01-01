import { expect, test } from "@playwright/test";

test("the front page shows the placeholder over a live connection", async ({
  page,
}) => {
  await page.goto("/");

  await expect(page.getByText("The harness is not built yet.")).toBeVisible();
  // Set by the client code, so this fails when the bundle does not load.
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
});
