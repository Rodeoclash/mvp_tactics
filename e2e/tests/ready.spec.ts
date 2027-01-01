import { expect, test } from "@playwright/test";
import { clickTile, enterRoom, tileCenter } from "./board";

/** Each way, as between a player and a server that is far away. */
const DELAY_MS = 75;

test("a move and an aim given just before Ready are the plan", async ({
  page,
}) => {
  await page.routeWebSocket(/\/live\/websocket/, (socket) => {
    const server = socket.connectToServer();
    socket.onMessage((message) => {
      setTimeout(() => server.send(message), DELAY_MS);
    });
    server.onMessage((message) => {
      setTimeout(() => socket.send(message), DELAY_MS);
    });
  });
  await page.goto("/");
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();
  await enterRoom(page, "Ada");
  await page.locator("#join-a").click();
  await page.locator("#add-sentry").click();
  await expect(page.locator("#side-hostile li")).toHaveCount(1);
  await page.locator("#lobby-ready").click();

  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-phase", "planning");
  // Nothing of the plan is waited for, so the server gets the aim after the press of Ready.
  await clickTile(page, 5, 11);
  const aim = await tileCenter(page, 5, 8);
  await page.mouse.click(aim.x, aim.y);
  await page.keyboard.press("Enter");

  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(page.locator("#plan-words")).toContainText(
    "Move 3 tiles, then aim.",
  );
  await expect(page.locator("#refusal")).toHaveCount(0);
});
