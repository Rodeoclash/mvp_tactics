import { expect, test } from "@playwright/test";
import { clickTile, enterRoom, tileCenter } from "./board";

/** `playback_step_ms` of config/config.exs. */
const STEP_MS = 500;

test("a player plans a move and an aim against a sentry, and sees them played", async ({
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
  const words = page.locator("#plan-words");
  const move = page.locator("#action-move");
  const aim = page.locator("#action-aim");
  const cells = async () =>
    page
      .locator("#steps li")
      .evaluateAll((all) => all.map((cell) => cell.dataset.state));
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(board).toHaveAttribute("data-turn", "1");
  await expect(page.locator("#clock")).toContainText("Turn 1 of");
  await expect(move).toHaveAttribute("aria-pressed", "true");
  expect(await cells()).toEqual(Array(8).fill("idle"));

  // A wall. What was chosen stays chosen.
  await clickTile(page, 6, 12);
  await expect(page.locator("#refusal")).toContainText("Nobody can stand");
  await expect(move).toHaveAttribute("aria-pressed", "true");

  // Squad A starts in the room at the left end of the map, which this tile is in.
  await clickTile(page, 5, 11);
  await expect(words).toHaveText("Move 3 tiles, without an aim.");
  await expect(page.locator("#refusal")).toHaveCount(0);
  await expect(aim).toHaveAttribute("aria-pressed", "true");

  // From another side, where the same tile is at another place on the page.
  await page.keyboard.press("e");
  await clickTile(page, 5, 8);
  const plan = "Move 3 tiles, then aim. Armed in step 5. Up to 4 shots.";
  const played = [
    ...["move", "move", "move", "arm"],
    ...["armed", "armed", "armed", "armed"],
  ];
  await expect(words).toHaveText(plan);
  expect(await cells()).toEqual(played);

  // A right click goes back to the move, and a new one keeps the aim.
  await clickTile(page, 5, 14, "right");
  await expect(move).toHaveAttribute("aria-pressed", "true");
  await clickTile(page, 4, 11);
  await expect(words).toContainText("Move 2 tiles, then aim.");
  await page.locator("#action-clear").click();
  await expect(words).toContainText("No plan yet.");
  await expect(move).toHaveAttribute("aria-pressed", "true");

  // An aim alone.
  await page.keyboard.press("f");
  await clickTile(page, 5, 8);
  await expect(words).toContainText("Stay and aim. Armed in step 2.");
  await page.keyboard.press("g");
  await clickTile(page, 5, 11);
  await expect(words).toHaveText(plan);

  // The view goes to the right while the key is down, so the tile goes to the left.
  const before = await tileCenter(page, 5, 11);
  await page.keyboard.down("d");
  await expect
    .poll(async () => (await tileCenter(page, 5, 11)).x)
    .toBeLessThan(before.x - 50);
  await page.keyboard.up("d");
  await expect(words).toHaveText(plan);

  // The clock of the page stands still, so that it shows each step for as long as it takes to
  // look, and none is missed when the browser is slow to draw.
  await page.clock.pauseAt(Date.now() + 1000);
  await page.locator("#ready-button").click();
  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(board).toHaveAttribute("data-playing-step", "1");
  expect(await cells()).toEqual(played);
  await page.clock.fastForward(STEP_MS / 2);
  for (const step of ["2", "3", "4", "5", "6", "7", "8", ""]) {
    await page.clock.fastForward(STEP_MS);
    await expect(board).toHaveAttribute("data-playing-step", step);
  }
  await page.clock.resume();

  await expect(board).toHaveAttribute("data-turn", "2", { timeout: 15_000 });
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(words).toContainText("Holding your aim. Armed in step 1.");
  expect(await cells()).toEqual(Array(8).fill("armed"));
});
