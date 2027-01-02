import { expect, type Page, test } from "@playwright/test";
import { clickTile, enterRoom, type Tile } from "./board";

/** Tiles that a bot keeps to the nearest player at most, by SPEC.md 8.3. */
const NEAR = 2;

/** Where the plan of the only teammate ends, as the board draws it, once there is one. */
async function botEnd(page: Page, id: string): Promise<Tile> {
  await expect
    .poll(() =>
      page.evaluate(() => Object.keys(window.__board?.mateEnds() ?? {})),
    )
    .toEqual([id]);
  const ends = await page.evaluate(() => window.__board?.mateEnds());
  if (!ends) throw new Error("the board has no test handle");
  return ends[id];
}

test("a bot on the squad plans with the player, and keeps close", async ({
  page,
}) => {
  await page.goto("/");
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();
  await enterRoom(page, "Ada");
  await page.locator("#join-a").click();
  await page.locator("#add-bot-a").click();
  await expect(page.locator("#side-a li")).toHaveCount(2);
  await page.locator("#add-sentry").click();
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  const bot = page.locator("#squad li:not([data-you])");
  // Where the player stands as each turn begins, and goes in it. The first is a start tile.
  for (const { turn, stands, goes } of [
    { turn: 1, stands: [2, 11], goes: [5, 14] },
    { turn: 2, stands: [5, 14], goes: [3, 9] },
  ]) {
    await expect(board).toHaveAttribute("data-turn", String(turn));
    await expect(board).toHaveAttribute("data-phase", "planning");
    // It has its plan before the player has one.
    await expect(bot).toHaveAttribute("data-state", "ready");
    const id = (await bot.getAttribute("id"))?.replace("member-", "") ?? "";
    const end = await botEnd(page, id);
    for (const axis of [0, 1]) {
      expect(Math.abs(end[axis] - stands[axis])).toBeLessThanOrEqual(NEAR);
    }

    await clickTile(page, goes[0], goes[1]);
    // It plans anew with the player, and keeps close to where that plan ends.
    await expect
      .poll(async () => {
        const end = await botEnd(page, id);
        return Math.max(
          ...[0, 1].map((axis) => Math.abs(end[axis] - goes[axis])),
        );
      })
      .toBeLessThanOrEqual(NEAR);
    await expect(page.locator("#action-aim")).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await page.locator("#ready-button").click();
    await expect(board).toHaveAttribute("data-turn", String(turn + 1), {
      timeout: 30_000,
    });
  }
});
