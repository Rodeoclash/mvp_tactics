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

/** Once the view has come to rest: it swings when it is turned, and glides to a character. */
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
