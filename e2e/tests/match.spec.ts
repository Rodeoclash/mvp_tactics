import { type Browser, expect, type Page, test } from "@playwright/test";
import {
  bar,
  clickTile,
  enterRoom,
  expectPlan,
  recordSteps,
  type Tile,
} from "./board";

interface Plan {
  move: Tile | null;
  aim: Tile | null;
  bar: string[];
}

/**
 * Turn by turn, in the room that squad A starts in, where the hunter does not see them. Ada has a
 * shotgun, which arms in 1 step, and Bob has a rifle, which takes 2. A move without an aim aims
 * ahead.
 */
const TURNS: { ada: Plan; bob: Plan }[] = [
  {
    ada: {
      move: [4, 10],
      aim: [4, 8],
      bar: bar(2, 1),
    },
    bob: {
      move: [4, 13],
      aim: [4, 15],
      bar: bar(2, 2),
    },
  },
  {
    ada: {
      move: [2, 9],
      aim: [5, 9],
      bar: bar(2, 1),
    },
    bob: {
      move: [2, 14],
      aim: null,
      bar: bar(2, 2),
    },
  },
  {
    ada: {
      move: null,
      aim: null,
      bar: bar(0, 0),
    },
    bob: {
      move: null,
      aim: [5, 14],
      bar: bar(0, 2),
    },
  },
  {
    ada: {
      move: [5, 10],
      aim: null,
      bar: bar(3, 1),
    },
    bob: {
      move: [5, 13],
      aim: [2, 13],
      bar: bar(3, 2),
    },
  },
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

async function makePlan(page: Page, turn: number, plan: Plan) {
  const board = page.locator("#board");
  await expect(board).toHaveAttribute("data-turn", String(turn), {
    timeout: 15_000,
  });
  await expect(board).toHaveAttribute("data-phase", "planning");
  if (plan.move) await clickTile(page, ...plan.move);
  else await page.keyboard.press("f");
  if (plan.aim) await clickTile(page, ...plan.aim);
  await expectPlan(page, plan);
}

test("two of a squad play several turns, and reload while one plays", async ({
  browser,
}) => {
  // Four turns, and the playback of each takes 4.5 seconds.
  test.setTimeout(180_000);

  const ada = await openPage(browser);
  await ada.goto("/");
  await expect(ada.locator("[data-phx-main].phx-connected")).toBeVisible();
  await ada.locator("#create-room").click();
  await enterRoom(ada, "Ada");
  await ada.locator("#join-a").click();
  await ada.locator("#add-hunter").click();
  await ada.locator("#gun-shotgun").click();

  const bob = await openPage(browser);
  await bob.goto(ada.url());
  await enterRoom(bob, "Bob");
  await expect(bob.locator("#side-a")).toContainText("Shotgun");
  await bob.locator("#join-a").click();
  await bob.locator("#gun-rifle").click();
  await expect(ada.locator("#side-a")).toContainText("Rifle");

  await ada.locator("#lobby-ready").click();
  await expect(bob.locator("#side-a")).toContainText("ready");
  await bob.locator("#lobby-ready").click();

  for (const [index, plans] of TURNS.entries()) {
    const turn = index + 1;
    await Promise.all([
      makePlan(ada, turn, plans.ada),
      makePlan(bob, turn, plans.bob),
    ]);
    const { move } = plans.bob;
    if (move) {
      await expect
        .poll(() => ada.evaluate(() => window.__board?.mateEnds()))
        .toEqual({ 2: move });
    }
    const reloads = RELOADS[turn];
    const pages = { ada, bob };
    const stays = reloads === "ada" ? bob : ada;
    const steps = await recordSteps(stays);

    await ada.locator("#ready-button").click();
    await expect(bob.locator("#member-1")).toHaveAttribute(
      "data-state",
      "ready",
    );
    await bob.locator("#ready-button").click();

    if (reloads) {
      const page = pages[reloads];
      const board = page.locator("#board");
      await expect(board).toHaveAttribute("data-phase", "action");
      await page.reload();
      // On a busy machine the page can take longer than the turn does to play.
      await expect(board).toHaveAttribute(
        "data-turn",
        new RegExp(`^(${turn}|${turn + 1})$`),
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
