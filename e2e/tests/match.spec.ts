import { type Browser, expect, type Page, test } from "@playwright/test";
import { clickTile, enterRoom, recordSteps } from "./board";

type Tile = [number, number];

/** Where each of them walks, turn by turn, and how many tiles that is. */
const WALKS: { ada: Tile; bob: Tile; tiles: number }[] = [
  { ada: [4, 14], bob: [31, 14], tiles: 3 },
  { ada: [4, 17], bob: [31, 17], tiles: 3 },
  { ada: [6, 17], bob: [29, 17], tiles: 2 },
  { ada: [4, 17], bob: [31, 17], tiles: 2 },
  { ada: [4, 14], bob: [31, 14], tiles: 3 },
];
/** What the board shows in an action phase, one after the other. */
const STEPS = ["1", "2", "3", "4", "5", "6", "7", "8", ""];
/** In the action phase of these, one of the two reloads the page. */
const RELOADS: Record<number, "ada" | "bob"> = { 2: "bob", 4: "ada" };

/** With a session of its own, because whoever shares one is the same player. */
async function openPage(browser: Browser): Promise<Page> {
  const context = await browser.newContext();
  return context.newPage();
}

async function planWalk(page: Page, turn: number, tile: Tile, tiles: number) {
  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-turn", String(turn), {
    timeout: 15_000,
  });
  await expect(board).toHaveAttribute("data-phase", "planning");
  await expect(page.locator("#orders li")).toHaveCount(0);
  await clickTile(page, ...tile);
  await expect(page.locator("#orders li")).toHaveText([
    new RegExp(`Move ${tiles} tiles`),
  ]);
}

test("two players play several turns, and reload while one plays", async ({
  browser,
}) => {
  // Five turns, and the playback of each takes 4.5 seconds.
  test.setTimeout(90_000);

  const ada = await openPage(browser);
  await ada.goto("/");
  await expect(ada.locator("[data-phx-main].phx-connected")).toBeVisible();
  await ada.locator("#create-room").click();
  await enterRoom(ada, "Ada");
  await ada.locator("#join-a").click();

  const bob = await openPage(browser);
  await bob.goto(ada.url());
  await enterRoom(bob, "Bob");
  await bob.locator("#join-b").click();
  await expect(ada.locator("#side-b")).toContainText("Bob");

  await ada.locator("#lobby-ready").click();
  await expect(bob.locator("#side-a")).toContainText("ready");
  await bob.locator("#lobby-ready").click();

  for (const [index, walk] of WALKS.entries()) {
    const turn = index + 1;
    await Promise.all([
      planWalk(ada, turn, walk.ada, walk.tiles),
      planWalk(bob, turn, walk.bob, walk.tiles),
    ]);
    const reloads = RELOADS[turn];
    const pages = { ada, bob };
    const stays = reloads === "ada" ? bob : ada;
    const steps = await recordSteps(stays);

    await ada.locator("#ready-button").click();
    await expect(ada.locator("#status")).toContainText("locked in");
    await bob.locator("#ready-button").click();

    for (const page of [ada, bob]) {
      await expect(page.locator("#board")).toHaveAttribute(
        "data-phase",
        "action",
      );
    }
    if (reloads) {
      const page = pages[reloads];
      await page.reload();
      await expect(page.locator("#board")).toHaveAttribute(
        "data-phase",
        "action",
      );
    }
    await expect(stays.locator("#board")).toHaveAttribute(
      "data-turn",
      String(turn + 1),
      { timeout: 15_000 },
    );
    // In order from the first to the last, and then none. A browser that is slow to draw
    // skips some, because the playback goes by the clock.
    const shown = await steps();
    expect(shown.at(0)).toBe("1");
    expect(shown.at(-1)).toBe("");
    expect(shown).toEqual(STEPS.filter((step) => shown.includes(step)));
  }
});
