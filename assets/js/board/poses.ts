import type { Aim, Clip, Pose } from "./scene";
import {
  clamp,
  headingBetween,
  headingOf,
  shortWay,
  smooth,
  type Track,
} from "./tracks";
import type { Direction, Tile } from "./wire";

/** Steps that somebody takes to turn to a tile, or to bring the gun up or down. */
export const AIM = 0.4;
/** Rounds of the walk for each tile. */
const WALK_ROUNDS = 0.75;

export const DOWN: Aim = { weight: 0, twist: 0 };

/** The body turns to the target at once, and the gun comes up once the cone is armed. */
export function aimAt(
  from: Tile,
  facing: Direction,
  target: Tile,
  armed: boolean,
): Aim {
  const same = from.join() === target.join();
  const heading = headingOf(facing);
  const twist = same ? 0 : shortWay(headingBetween(from, target) - heading);
  return { weight: armed ? 1 : 0, twist };
}

export function aimBetween(from: Aim, to: Aim, part: number): Aim {
  return {
    weight: from.weight + (to.weight - from.weight) * part,
    twist: from.twist + (to.twist - from.twist) * part,
  };
}

/** Standing, aiming, walking, and opening doors. `idle` is the part of the clip for standing. */
export function stance(
  track: Track,
  opened: number[],
  aim: Aim,
  time: number,
  idle: number,
): Pose[] {
  const poses: Pose[] = [{ clip: "Idle_Gun", part: idle, weight: 1 }];
  blend(poses, "Idle_Gun_Pointing", idle, aim.weight);
  const rounds = (track.walkedAt(time) * WALK_ROUNDS) % 1;
  blend(poses, "Walk", rounds, track.paceAt(time));
  for (const at of opened) {
    blend(poses, "Interact", clamp(time - at), swell(time - at, 0.2));
  }
  return poses;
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
