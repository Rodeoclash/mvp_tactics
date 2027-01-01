import { expect, test } from "@playwright/test";

declare global {
  interface Window {
    __board?: { tileCenter(x: number, y: number): { x: number; y: number } };
  }
}

test("a player plans a turn against a sentry, and sees it played", async ({
  page,
}) => {
  await page.goto("/");
  // Set by the client code, and buttons do nothing before it.
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();

  await page.locator("#name").fill("Ada");
  await page.locator("#save-name").click();

  await page.locator("#join-a").click();
  await expect(page.locator("#side-a")).toContainText("Ada");
  await page.locator("#add-sentry").click();
  await expect(page.locator("#side-hostile li")).toHaveCount(1);
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(board).toHaveAttribute("data-turn", "1");
  await expect(board).toHaveAttribute("data-orders", "0");

  // Squad A starts in the room at the left end of the map, which this tile is in.
  const walkTo = await page.evaluate(() => window.__board?.tileCenter(5, 11));
  if (!walkTo) throw new Error("the board has no test handle");
  await page.keyboard.press("g");
  await page.mouse.click(walkTo.x, walkTo.y);
  await expect(board).toHaveAttribute("data-orders", "1");
  await expect(board).toHaveAttribute("data-refusal", "");

  // From another side, where the same tile is at another place on the page.
  await page.keyboard.press("e");
  const faceTo = await page.evaluate(() => window.__board?.tileCenter(5, 8));
  if (!faceTo) throw new Error("the board has no test handle");
  await page.keyboard.press("t");
  await page.mouse.click(faceTo.x, faceTo.y);
  await expect(board).toHaveAttribute("data-orders", "2");
  await expect(board).toHaveAttribute("data-refusal", "");
  await expect(board.locator("[data-step='4'] .action")).toHaveText("Face");

  await page.locator("#ready-button").click();
  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(board).toHaveAttribute("data-playing-step", "2");
  await expect(board).toHaveAttribute("data-playing-step", "6");

  await expect(board).toHaveAttribute("data-turn", "2", { timeout: 15_000 });
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(board).toHaveAttribute("data-orders", "0");
});
