import { expect, test } from "@playwright/test";
import { enterRoom } from "./board";

/** Each way, as between a player and a server that is far away. */
const DELAY_MS = 75;

test("orders given just before Ready are part of the plan", async ({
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
  for (const key of ["x", "x", "x", "Enter"]) await page.keyboard.press(key);

  await expect(board).toHaveAttribute("data-phase", "action");
  await expect(page.locator("#orders li")).toHaveCount(3);
  await expect(page.locator("#refusal")).toHaveCount(0);
});
