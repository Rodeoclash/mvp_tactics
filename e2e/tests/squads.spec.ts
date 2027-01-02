import { expect, test } from "@playwright/test";
import { bar, clickTile, enterRoom, expectPlan } from "./board";

test("a player on squad C plays a turn against bots on the three others", async ({
  page,
}) => {
  await page.goto("/");
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();
  await enterRoom(page, "Ada");
  await page.locator("#join-c").click();
  for (const side of ["a", "b", "d"]) {
    await page.locator(`#add-bot-${side}`).click();
  }
  await expect(page.locator("#squads > section")).toHaveCount(4);
  for (const side of ["a", "b", "c", "d"]) {
    await expect(page.locator(`#side-${side} li`)).toHaveCount(1);
  }
  await expect(page.locator("#side-c")).toContainText("Ada");
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(page.locator("#squad")).toHaveAttribute("data-side", "c");
  // Nobody of the other squads is shown as one of this one.
  await expect(page.locator("#squad li")).toHaveCount(1);

  // Squad C starts at the top of the yard, with its first member at 17, 1.
  await clickTile(page, 15, 3);
  await expectPlan(page, { move: [15, 3], aim: null, bar: bar(2, 1) });
  await page.locator("#ready-button").click();
  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(board).toHaveAttribute("data-turn", "2", { timeout: 30_000 });
  await expect(board).toHaveAttribute("data-phase", "planning");
});
