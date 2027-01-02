import { expect, type Page, test } from "@playwright/test";
import { enterRoom } from "./board";

/** Two of whom the squad knows only where they lie, in the room that squad A starts in. */
const BODIES = [
  { id: 98, kind: "player", side: "b", tile: [4, 13] },
  { id: 99, kind: "hunter", side: "hostile", tile: [5, 11] },
];
/** Of the pixels of the board, how many they can take up at most, with the walls that clear. */
const SMALL = 0.06;

/** The board alone, once the models are there and it stands still. */
async function picture(page: Page): Promise<string> {
  await page.waitForLoadState("networkidle");
  let last = "";
  await expect
    .poll(async () => {
      const before = last;
      const shot = await page.screenshot({
        style: "[data-hud] { visibility: hidden }",
      });
      last = shot.toString("base64");
      return last === before;
    })
    .toBe(true);
  return last;
}

/** How much of the one picture is not the same in the other, from 0 to 1. */
async function difference(page: Page, a: string, b: string): Promise<number> {
  return page.evaluate(
    async (pictures) => {
      const [one, other] = await Promise.all(
        pictures.map(async (picture) => {
          const image = new Image();
          image.src = `data:image/png;base64,${picture}`;
          await image.decode();
          const canvas = new OffscreenCanvas(image.width, image.height);
          const context = canvas.getContext("2d");
          if (!context) throw new Error("the browser has no 2d canvas");
          context.drawImage(image, 0, 0);
          const { data } = context.getImageData(
            0,
            0,
            image.width,
            image.height,
          );
          return new Uint32Array(data.buffer);
        }),
      );
      const changed = one.filter((pixel, at) => pixel !== other[at]);
      return changed.length / one.length;
    },
    [a, b],
  );
}

test("bodies that the squad comes upon are no bigger than anybody else", async ({
  page,
}) => {
  // It takes a fight out of sight to come upon one, so the browser is told of them.
  let thereAreSome = false;
  await page.routeWebSocket(/\/live\/websocket/, (socket) => {
    const server = socket.connectToServer();
    server.onMessage((message) => {
      const told =
        thereAreSome && typeof message === "string"
          ? message.replaceAll(
              '"bodies":[]',
              `"bodies":${JSON.stringify(BODIES)}`,
            )
          : message;
      socket.send(told);
    });
  });

  await page.goto("/");
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
  await page.locator("#create-room").click();
  await enterRoom(page, "Ada");
  await page.locator("#join-a").click();
  await page.locator("#add-hunter").click();
  await page.locator("#lobby-ready").click();
  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-phase", "planning");
  const without = await picture(page);

  thereAreSome = true;
  await page.reload();
  await expect(board).toHaveAttribute("data-phase", "planning");
  const changed = await difference(page, without, await picture(page));
  expect(changed).toBeGreaterThan(0);
  expect(changed).toBeLessThan(SMALL);
});
