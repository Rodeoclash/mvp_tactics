import type { Direction, Tile } from "./wire";

// Times are in steps: 2.5 is the middle of the third step of an action phase.

/** At both ends of a walk, the time in which it gets up to speed, or slows down. */
const EASE = 0.2;
/** The time in which it makes up for that, by being a little faster. */
const CATCH_UP = 1;
/** Before and after the middle of a tile, the time in which a corner is rounded. */
const CORNER = 0.25;
/** The time that somebody who stood takes to turn to where a walk goes. */
const SET_OFF = 0.35;
/** Before and after a moment, the time over which the pace is taken. */
const PACE = 0.2;

/** Rounds of the walk, and of the run, for each tile. */
const WALK_ROUNDS = 0.75;
const RUN_ROUNDS = 0.5;

interface Leg {
  from: Tile;
  to: Tile;
  start: number;
  end: number;
  /** Tiles in a step. */
  pace: number;
}

interface Turn {
  start: number;
  over: number;
  by: number;
}

/**
 * Where a character is, and which way it looks, at any time of an action phase. It is in the
 * middle of a tile at the time that it was given for it, and never stops between two legs
 * that follow each other.
 */
export class Track {
  private readonly legs: Leg[] = [];
  private readonly turns: Turn[] = [];
  private readonly firstHeading: number;
  private lastHeading: number;

  constructor(
    private readonly first: Tile,
    facing: Direction,
  ) {
    this.firstHeading = headingOf(facing);
    this.lastHeading = this.firstHeading;
  }

  /** In the order of time. */
  go(from: Tile, to: Tile, start: number, end: number): void {
    const before = this.legs.at(-1);
    const heading = headingBetween(from, to);
    if (before?.end === start) {
      this.turn(heading, start - CORNER, 2 * CORNER);
    } else {
      this.turn(heading, start, SET_OFF);
    }
    const tiles = Math.max(
      Math.abs(to[0] - from[0]),
      Math.abs(to[1] - from[1]),
    );
    this.legs.push({ from, to, start, end, pace: tiles / (end - start) });
  }

  /** The short way round. */
  turn(heading: number, start: number, over: number): void {
    const by = shortWay(heading - this.lastHeading);
    if (Math.abs(by) < 0.001) return;
    this.lastHeading += by;
    this.turns.push({ start, over, by });
  }

  isWalkingAt(time: number): boolean {
    return this.legs.some(({ start, end }) => start < time && time <= end);
  }

  headingAt(time: number): number {
    return this.turns.reduce(
      (heading, { start, over, by }) =>
        heading + by * smooth((time - start) / over),
      this.firstHeading,
    );
  }

  /** Tiles in a step. */
  paceAt(time: number): number {
    let pace = 0;
    for (const { start, end, pace: own } of this.legs) {
      const shared = Math.min(end, time + PACE) - Math.max(start, time - PACE);
      if (shared > 0) pace += (own * shared) / (2 * PACE);
    }
    return pace;
  }

  /** How many rounds of the walk, or the run, it has made since the beginning. */
  roundsAt(time: number): number {
    const eased = this.ease(time);
    return this.legs.reduce((rounds, { start, end, pace }) => {
      const walked = pace * (Math.min(eased, end) - start);
      if (walked <= 0) return rounds;
      return rounds + walked * (pace > 1 ? RUN_ROUNDS : WALK_ROUNDS);
    }, 0);
  }

  at(time: number): Tile {
    const eased = this.ease(time);
    for (let index = 1; index < this.legs.length; index++) {
      const corner = this.legs[index].start;
      const next = this.legs[index - 1].end === corner;
      if (!next || Math.abs(eased - corner) >= CORNER) continue;
      // A curve that touches both legs, with the middle of the tile to pull it.
      const part = (eased - corner + CORNER) / (2 * CORNER);
      const into = between(
        this.straight(corner - CORNER),
        this.legs[index].from,
        part,
      );
      const out = between(
        this.legs[index].from,
        this.straight(corner + CORNER),
        part,
      );
      return between(into, out, part);
    }
    return this.straight(eased);
  }

  /** Index of the last leg that has begun, or -1. */
  private lastLeg(time: number): number {
    const next = this.legs.findIndex(({ start }) => start > time);
    return next < 0 ? this.legs.length - 1 : next - 1;
  }

  /** Without rounding. */
  private straight(time: number): Tile {
    const leg = this.legs[this.lastLeg(time)];
    if (!leg) return this.first;
    const { from, to, start, end } = leg;
    return between(from, to, clamp((time - start) / (end - start)));
  }

  /** The time, bent at both ends of a walk so that it starts and stops softly. */
  private ease(time: number): number {
    const { legs } = this;
    let first = this.lastLeg(time);
    if (first < 0) return time;
    let last = first;
    while (first > 0 && legs[first - 1].end === legs[first].start) first--;
    while (legs[last + 1]?.start === legs[last].end) last++;

    const { start } = legs[first];
    const { end } = legs[last];
    const over = Math.min(CATCH_UP, (end - start) / 2);
    if (time >= end) return time;
    if (time < start + over)
      return start + over * setOff((time - start) / over, EASE / over);
    if (time > end - over)
      return end - over * setOff((end - time) / over, EASE / over);
    return time;
  }
}

/** Around the axis that points up, for a model whose front is towards +z. */
export function headingOf([dx, dy]: Direction): number {
  return Math.atan2(dx, dy);
}

export function headingBetween([x1, y1]: Tile, [x2, y2]: Tile): number {
  return Math.atan2(x2 - x1, y2 - y1);
}

export function shortWay(angle: number): number {
  return Math.atan2(Math.sin(angle), Math.cos(angle));
}

export function clamp(part: number): number {
  return Math.min(1, Math.max(0, part));
}

/** From 0 to 1, slow at both ends. */
export function smooth(part: number): number {
  const at = clamp(part);
  return at * at * (3 - 2 * at);
}

/** From 0 to 1, gathering speed in the first `ease` of it, and even after that. */
function setOff(part: number, ease: number): number {
  const speed = 1 / (1 - ease / 2);
  if (part < ease) return (speed * part * part) / (2 * ease);
  return speed * (part - ease / 2);
}

function between([x1, y1]: Tile, [x2, y2]: Tile, part: number): Tile {
  return [x1 + (x2 - x1) * part, y1 + (y2 - y1) * part];
}
