import { expect, test } from "@playwright/test";
import { clickTile, enterRoom, tileCenter } from "./board";

/** `playback_step_ms` of config/config.exs. */
const STEP_MS = 500;

test("a player plans a turn against a sentry, and sees it played", async ({
  page,
}) => {
  await page.clock.install();
  await page.goto("/");
  // Set by the client code, and buttons do nothing before it.
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();

  await enterRoom(page, "Ada");

  await page.locator("#join-a").click();
  await expect(page.locator("#side-a")).toContainText("Ada");
  await page.locator("#add-sentry").click();
  await expect(page.locator("#side-hostile li")).toHaveCount(1);
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  const orders = page.locator("#orders li");
  const left = page.locator("#dots [data-state='left']");
  const spent = page.locator("#dots [data-state='spent']");
  const banked = page.locator("#bank [data-state='banked']");
  const move = page.locator("#action-move");
  const turn = page.locator("#action-face");
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(board).toHaveAttribute("data-turn", "1");
  await expect(left).toHaveCount(8);
  await expect(move).toHaveAttribute("aria-pressed", "true");

  // Squad A starts in the room at the left end of the map, which this tile is in.
  await clickTile(page, 5, 11);
  await expect(orders).toHaveText([/Move 3 tiles/]);
  await expect(left).toHaveCount(5);
  await expect(spent).toHaveCount(3);

  // From another side, where the same tile is at another place on the page.
  await page.keyboard.press("e");
  await turn.click();
  await expect(turn).toHaveAttribute("aria-pressed", "true");
  await clickTile(page, 5, 8);
  await expect(orders).toHaveText([/Move/, /Turn/]);
  await expect(left).toHaveCount(4);
  await expect(move).toHaveAttribute("aria-pressed", "true");

  // Behind the character now. What was chosen stays chosen.
  await page.keyboard.press("f");
  await clickTile(page, 5, 14);
  await expect(page.locator("#refusal")).toContainText("Not in front of you");
  await expect(page.locator("#action-shot")).toHaveAttribute(
    "aria-pressed",
    "true",
  );
  await clickTile(page, 5, 14, "right");
  await expect(move).toHaveAttribute("aria-pressed", "true");

  await page.locator("#action-wait").click();
  await expect(orders).toHaveCount(3);
  await expect(page.locator("#refusal")).toHaveCount(0);
  await expect(left).toHaveCount(4);
  await page.locator("#action-undo").click();
  await expect(orders).toHaveCount(2);

  // The view goes to the right while the key is down, so the tile goes to the left.
  const before = await tileCenter(page, 5, 11);
  await page.keyboard.down("d");
  await expect
    .poll(async () => (await tileCenter(page, 5, 11)).x)
    .toBeLessThan(before.x - 50);
  await page.keyboard.up("d");
  await expect(orders).toHaveCount(2);

  // The clock of the page stands still, so that it shows each step for as long as it takes to
  // look, and none is missed when the browser is slow to draw.
  await page.clock.pauseAt(Date.now() + 1000);
  await page.locator("#ready-button").click();
  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(board).toHaveAttribute("data-playing-step", "1");
  await page.clock.fastForward(STEP_MS / 2);
  for (const step of ["2", "3", "4", "5", "6", "7", "8", ""]) {
    await page.clock.fastForward(STEP_MS);
    await expect(board).toHaveAttribute("data-playing-step", step);
  }
  await page.clock.resume();

  await expect(board).toHaveAttribute("data-turn", "2", { timeout: 15_000 });
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(orders).toHaveCount(0);
  await expect(left).toHaveCount(8);
  await expect(banked).toHaveCount(4);
});
