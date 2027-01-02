import { expect, type Page } from "@playwright/test";

declare global {
  interface Window {
    __board?: {
      tileCenter(x: number, y: number): { x: number; y: number };
      isStill(): boolean;
      mateEnds(): Record<string, [number, number]>;
    };
    __steps?: (string | null)[];
  }
}

export async function tileCenter(page: Page, x: number, y: number) {
  const at = await page.evaluate(
    ([x, y]) => window.__board?.tileCenter(x, y),
    [x, y],
  );
  if (!at) throw new Error("the board has no test handle");
  return at;
}

/** Once the view has come to rest: it swings when it is turned, and goes softly to a character. */
export async function clickTile(
  page: Page,
  x: number,
  y: number,
  button: "left" | "right" = "left",
): Promise<void> {
  await expect
    .poll(() => page.evaluate(() => window.__board?.isStill()))
    .toBe(true);
  const at = await tileCenter(page, x, y);
  await page.mouse.click(at.x, at.y, { button });
}

/** From the page that asks for a name to the lobby. */
export async function enterRoom(page: Page, name: string): Promise<void> {
  await page.locator("#name").fill(name);
  await page.locator("#save-name").click();
  await expect(page.locator("#side-none")).toContainText(name);
  await expect(page.locator("[data-phx-main].phx-connected")).toBeVisible();
}

/**
 * What the bar shows of a plan that walks so many tiles and then arms for so many steps, out of
 * the 8 of a turn.
 */
export function bar(moves: number, arms: number): string[] {
  return [
    ...Array(moves).fill("move"),
    ...Array(arms).fill("arm"),
    ...Array(8 - moves - arms).fill("armed"),
  ];
}

export type Tile = readonly [number, number];

/** The plan that the server took, and what the bar shows of it. */
export async function expectPlan(
  page: Page,
  plan: { move: Tile | null; aim: Tile | null; bar: string[] },
): Promise<void> {
  await expect
    .poll(() =>
      page.locator("#panel").evaluate((panel) => ({
        move: panel.dataset.move ?? null,
        aim: panel.dataset.aim ?? null,
        bar: [...panel.querySelectorAll<HTMLElement>("#steps li")].map(
          (cell) => cell.dataset.state,
        ),
      })),
    )
    .toEqual({
      move: plan.move?.join() ?? null,
      aim: plan.aim?.join() ?? null,
      bar: plan.bar,
    });
}

/**
 * Notes each step that the board shows from now on, as `data-playing-step` has it, and answers
 * how to read them. An expectation looks twice a second at most, and would miss some.
 */
export async function recordSteps(
  page: Page,
): Promise<() => Promise<(string | null)[]>> {
  await page.locator("#board").evaluate((board) => {
    const steps: (string | null)[] = [];
    window.__steps = steps;
    new MutationObserver(() => {
      const step = board.getAttribute("data-playing-step");
      if (step !== (steps.at(-1) ?? "")) steps.push(step);
    }).observe(board, { attributeFilter: ["data-playing-step"] });
  });
  return () => page.evaluate(() => window.__steps ?? []);
}
