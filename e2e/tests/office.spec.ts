import { expect, test } from "@playwright/test";
import { clickTile, enterRoom, type Tile } from "./board";

/** In the reception, where squad A starts, two tiles from the first start tile. */
const MOVE: Tile = [2, 9];

test("a player changes the name, picks the office, and plays a turn in it", async ({
  page,
}) => {
  await page.goto("/");
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();
  await enterRoom(page, "Ada");

  await page.locator("#change-name").click();
  await page.locator("#name").fill("Eve");
  await page.locator("#save-name").click();
  await expect(page.locator("#your-name strong")).toHaveText("Eve");
  // The form goes on to the session, and the page is loaded again after it.
  await expect(page.locator("#name-form")).toBeHidden();
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();

  // Nobody is asked for a name twice in one browser.
  await page.locator("#leave").click();
  await page.locator("#create-room").click();
  await expect(page.locator("#your-name strong")).toHaveText("Eve");

  await page.locator("#map-office01").click();
  await expect(page.locator("#map-office01")).toHaveAttribute(
    "aria-pressed",
    "true",
  );
  await page.locator("#join-a").click();
  await page.locator("#add-sentry").click();
  await expect(page.locator("#side-hostile li")).toHaveCount(1);
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(board).toHaveAttribute("data-turn", "1");
  await clickTile(page, ...MOVE);
  await expect(page.locator("#panel")).toHaveAttribute(
    "data-move",
    MOVE.join(),
  );
  await page.locator("#ready-button").click();
  await expect(board).toHaveAttribute("data-turn", "2", { timeout: 30_000 });
  await expect(board).toHaveAttribute("data-phase", "planning");
});
