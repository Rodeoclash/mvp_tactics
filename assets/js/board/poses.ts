import type { Aim, Clip, Pose } from "./scene";
import { headingBetween, headingOf, shortWay, smooth } from "./tracks";
import type { Direction, Tile } from "./wire";

/** How far a gun is up that is not armed yet. It comes all the way up when it is. */
const RAISED = 0.7;

export const DOWN: Aim = { weight: 0, twist: 0 };

export function aimAt(
  from: Tile,
  facing: Direction,
  target: Tile,
  armed: boolean,
): Aim {
  const same = from.join() === target.join();
  const heading = headingOf(facing);
  const twist = same ? 0 : shortWay(headingBetween(from, target) - heading);
  return { weight: armed ? 1 : RAISED, twist };
}

export function aimBetween(from: Aim, to: Aim, part: number): Aim {
  return {
    weight: from.weight + (to.weight - from.weight) * part,
    twist: from.twist + (to.twist - from.twist) * part,
  };
}

/** Puts a clip over the poses that are there. */
export function blend(
  poses: Pose[],
  clip: Clip,
  part: number,
  weight: number,
): void {
  if (weight <= 0) return;
  for (const pose of poses) pose.weight *= 1 - weight;
  poses.push({ clip, part, weight });
}

/** From 0 up to 1 and back to 0, with `edge` as the part that each of these takes. */
export function swell(part: number, edge: number): number {
  return Math.min(smooth(part / edge), smooth((1 - part) / (2 * edge)));
}
