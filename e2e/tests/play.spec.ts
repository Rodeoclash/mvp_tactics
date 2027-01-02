import { expect, test } from "@playwright/test";
import { bar, clickTile, enterRoom, expectPlan, tileCenter } from "./board";

/** `playback_step_ms` of config/config.exs. */
const STEP_MS = 500;
/** No plan, and without a cone that is up. */
const NO_PLAN = { move: null, aim: null, bar: Array(8).fill("idle") };
/** The one that is played. */
const PLAN = { move: [5, 11], aim: [5, 8], bar: bar(3, 1) } as const;

test("a player plans a move and an aim against a hunter, and sees them played", async ({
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
  await page.locator("#add-hunter").click();
  await expect(page.locator("#side-hostile li")).toHaveCount(1);
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  const move = page.locator("#action-move");
  const aim = page.locator("#action-aim");
  const ready = page.locator("#ready-button");
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(board).toHaveAttribute("data-turn", "1");
  await expect(page.locator("#turn")).toContainText("Turn 1 /");
  await expect(move).toHaveAttribute("aria-pressed", "true");
  await expectPlan(page, NO_PLAN);

  // A wall. The pointer says so, and what was chosen stays chosen.
  await clickTile(page, 6, 12);
  await expect(page.locator("#board canvas").first()).toHaveCSS(
    "cursor",
    "not-allowed",
  );
  await expect(move).toHaveAttribute("aria-pressed", "true");
  await expectPlan(page, NO_PLAN);

  // Squad A starts in the room at the left end of the map, which this tile is in.
  await clickTile(page, 5, 11);
  await expectPlan(page, { ...PLAN, aim: null });
  await expect(aim).toHaveAttribute("aria-pressed", "true");

  // From another side, where the same tile is at another place on the page.
  await page.keyboard.press("e");
  await clickTile(page, 5, 8);
  await expectPlan(page, PLAN);

  // A right click goes back to the move, and a new one keeps the aim.
  await clickTile(page, 5, 14, "right");
  await expect(move).toHaveAttribute("aria-pressed", "true");
  await clickTile(page, 4, 11);
  await expectPlan(page, {
    move: [4, 11],
    aim: [5, 8],
    bar: bar(2, 1),
  });
  await page.locator("#action-clear").click();
  await expectPlan(page, NO_PLAN);
  await expect(move).toHaveAttribute("aria-pressed", "true");

  // An aim alone.
  await page.keyboard.press("f");
  await clickTile(page, 5, 8);
  await expectPlan(page, { move: null, aim: [5, 8], bar: bar(0, 1) });
  await page.keyboard.press("g");
  await clickTile(page, 5, 11);
  await expectPlan(page, PLAN);

  // The view goes to the right while the key is down, so the tile goes to the left.
  const before = await tileCenter(page, 5, 11);
  await page.keyboard.down("d");
  await expect
    .poll(async () => (await tileCenter(page, 5, 11)).x)
    .toBeLessThan(before.x - 50);
  await page.keyboard.up("d");
  await expectPlan(page, PLAN);

  // The clock of the page stands still, so that it shows each step for as long as it takes to
  // look, and none is missed when the browser is slow to draw.
  await page.clock.pauseAt(Date.now() + 1000);
  await ready.click();
  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(board).toHaveAttribute("data-playing-step", "1");
  await expect(ready).toBeDisabled();
  await expectPlan(page, PLAN);
  await page.clock.fastForward(STEP_MS / 2);
  for (const step of ["2", "3", "4", "5", "6", "7", "8", ""]) {
    await page.clock.fastForward(STEP_MS);
    await expect(board).toHaveAttribute("data-playing-step", step);
  }
  await page.clock.resume();

  await expect(board).toHaveAttribute("data-turn", "2", { timeout: 15_000 });
  await expect(board).toHaveAttribute("data-phase", "planning");
  // The cone stays up.
  await expectPlan(page, { move: null, aim: null, bar: bar(0, 0) });
});
