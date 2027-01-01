import { enemyName, nameOf, squadColor, TEAM_STRENGTH } from "./plans";
import { aimAt, aimBetween, blend, DOWN, swell } from "./poses";
import type {
  Aim,
  Flight,
  Mark,
  Motion,
  Pawn,
  Pose,
  Scene,
  SceneCone,
  SceneDoor,
} from "./scene";
import { clamp, headingOf, smooth, Track } from "./tracks";
import type {
  ActionEvent,
  Direction,
  Enemy,
  Ghost,
  GunId,
  PlanningEvent,
  Shot,
  Side,
  StepView,
  Tile,
} from "./wire";

// Times are in steps, as in tracks.ts.

/** Into its step, when a shot is fired. */
const FIRE = 0.5;
/** That a shot is under way: for any, and for each tile. */
const TRAVEL = 0.16;
const TRAVEL_TILE = 0.012;
/** Into its step, when somebody is hurt whose shot was not sent. */
const HURT = 0.7;
/** That an arm takes to come up or down. */
const AIM = 0.4;
const RECOIL = 0.6;
const REACTION = 0.5;
const FALL = 1.3;
const FLASH = 0.35;
/** That a cone takes to calm down after it fired. */
const FIRED = 0.7;
/** That a health bar takes to go down. */
const DRAIN = 0.25;
/** That doors, light, and cones take to change. */
const CHANGE = 0.5;
/** That a cone takes to look armed. It can fire in the step in which it begins to. */
const ARMED = 0.3;
const MARK = 1;
/** That everything takes to come to rest after the last step. */
const REST = 1;

/** Of the clip for standing. */
const IDLE_MS = 1700;
/** Rounds of the walk for each tile. */
const WALK_ROUNDS = 0.75;

/** An action phase, and the planning phase before it, which has the map and the names. */
export interface Recording {
  before: PlanningEvent;
  action: ActionEvent;
}

/** A member of the squad, or an enemy for as long as it is seen without a break. */
interface Actor {
  id: number;
  side: Side;
  facing: Direction;
  gun: GunId;
  track: Track;
  /** When an enemy comes into sight, and goes out of it. */
  enters: number | null;
  leaves: number | null;
  dies: number | null;
  /** As each step leaves it, and before the first one. */
  aims: Map<number, Aim>;
  health: { at: number; left: number }[];
  hits: number[];
  fired: number[];
  opened: number[];
  /** When somebody was in the way, and whether it was walking until then. */
  stopped: { at: number; walking: boolean }[];
  /** Where an enemy was seen, and when. */
  seen: { at: number; tile: Tile }[];
}

/** A recording that is being played, or has been played to its end. */
export class Playback {
  private readonly actors: Actor[];

  constructor(
    readonly recording: Recording,
    readonly isReplay: boolean,
    private readonly startedAt: number,
  ) {
    this.actors = [...squadOf(recording), ...enemiesOf(recording)];
  }

  isOver(now: number): boolean {
    return this.time(now) >= this.recording.action.steps.length;
  }

  /** Index of the step that is shown. It stays at the last one. */
  index(now: number): number {
    const last = this.recording.action.steps.length - 1;
    return Math.max(0, Math.min(Math.floor(this.time(now)), last));
  }

  scene(now: number): Scene {
    const { before, action } = this.recording;
    const { steps } = action;
    const time = Math.max(0, Math.min(this.time(now), steps.length + REST));
    const index = this.index(now);
    const step = steps[index];
    const last = index === 0 ? before.view : steps[index - 1];
    const change = smooth((time - index) / CHANGE);
    const label = (id: number) => nameOf(before, id);

    const pawns: Pawn[] = [];
    const bodies: Scene["bodies"] = [];
    for (const actor of this.actors) {
      const { id, side, track, facing, gun, dies } = actor;
      const name =
        side === before.view.side ? label(id) : enemyName(before, id, gun);
      const at = track.at(time);
      if (dies !== null && time >= dies) {
        const fall = {
          at,
          heading: track.headingAt(dies),
          part: clamp((time - dies) / FALL),
          flash: flashOf(actor, time),
          gun,
        };
        const tile: Tile = [Math.round(at[0]), Math.round(at[1])];
        bodies.push({ id, side, tile, label: label(id), fall });
        continue;
      }
      const motion = this.motionOf(actor, time);
      if (motion.alpha === 0) continue;
      pawns.push({
        id,
        side,
        at: bumped(actor, time),
        facing,
        label: name,
        health: healthOf(actor, time),
        gun,
        you: id === before.you,
        aim: DOWN,
        motion,
      });
    }
    for (const { id, tile, alive } of before.view.own) {
      if (!alive)
        bodies.push({ id, side: before.view.side, tile, label: label(id) });
    }
    const falling = new Set(
      this.actors.filter(({ dies }) => dies !== null).map(({ id }) => id),
    );
    for (const body of step.bodies) {
      if (!falling.has(body.id))
        bodies.push({ ...body, label: label(body.id) });
    }

    return {
      map: before.view.map,
      doors: doorsOf(step, last, change),
      visible: step.visible,
      fading: { tiles: last.visible, part: change },
      squad: before.view.side,
      maxHealth: before.max_health,
      tints: [],
      cones: conesOf(step, last, time - index, before.you),
      pawns,
      bodies,
      ghosts: step.ghosts.map((ghost) => ({
        ...ghost,
        label: enemyName(before, ghost.id, ghost.gun),
      })),
      trails: this.trails(time, step.ghosts),
      ways: [],
      shots: this.flights(time),
      marks: this.marks(time),
      hover: null,
      spot: null,
      follow: pawns.find(({ you }) => you)?.at ?? null,
      playing: time < steps.length + REST,
    };
  }

  private time(now: number): number {
    return (now - this.startedAt) / this.recording.action.step_ms;
  }

  private motionOf(actor: Actor, time: number): Motion {
    const { track, fired, hits, opened, stopped } = actor;
    const aim = aimOf(actor, time);
    const rounds = (track.walkedAt(time) * WALK_ROUNDS) % 1;
    const idle = this.idlePart(time);

    const poses: Pose[] = [{ clip: "Idle_Gun", part: idle, weight: 1 }];
    blend(poses, "Idle_Gun_Pointing", idle, aim.weight);
    blend(poses, "Walk", rounds, track.paceAt(time));
    for (const at of opened) {
      const part = time - at;
      blend(poses, "Interact", clamp(part), swell(part, 0.2));
    }
    for (const at of fired) {
      const part = (time - at) / RECOIL;
      blend(poses, "Idle_Gun_Shoot", clamp(part), swell(part, 0.1));
    }
    for (const at of hits) {
      const part = (time - at) / REACTION;
      blend(poses, "HitRecieve", clamp(part), swell(part, 0.15));
    }

    // Somebody who is stopped looks left and right.
    const shake = stopped.reduce((angle, { at }) => {
      const part = clamp((time - at) / 0.9);
      return angle + 0.4 * Math.sin(part * 4 * Math.PI) * (1 - part);
    }, 0);

    return {
      heading: track.headingAt(time) + shake,
      twist: aim.twist,
      poses,
      alpha: alphaOf(actor, time),
      flash: flashOf(actor, time),
    };
  }

  /** Whole rounds from the first step to the last, so that it ends as it rests. */
  private idlePart(time: number): number {
    const { steps, step_ms } = this.recording.action;
    const rounds = Math.round((steps.length * step_ms) / IDLE_MS);
    return (Math.min(1, time / steps.length) * rounds) % 1;
  }

  /** What is known from before, while it still stands for something, and what is seen now. */
  private trails(time: number, ghosts: Ghost[]): Scene["trails"] {
    const known = new Set(ghosts.map(({ id }) => id));
    const seen = this.actors.filter(({ seen }) =>
      seen.some(({ at }) => at <= time),
    );
    const again = new Set(seen.map(({ id }) => id));
    return [
      ...this.recording.before.view.trails.filter(
        ({ id }) => known.has(id) && !again.has(id),
      ),
      ...seen.map(({ id, side, seen, track }) => {
        const piece = seen
          .filter(({ at }) => at <= time)
          .map(({ tile }) => tile);
        return { id, side, pieces: [[...piece, track.at(time)]] };
      }),
    ];
  }

  private flights(time: number): Flight[] {
    return this.recording.action.steps.flatMap(({ shots }, index) => {
      const age = time - index - FIRE;
      if (age < 0 || age > 1.5) return [];
      return shots.map((shot) => ({ ...shot, age, travel: travelOf(shot) }));
    });
  }

  private marks(time: number): Mark[] {
    const marks: Mark[] = [];
    const show = (at: number, mark: Mark) => {
      if (time >= at && time < at + MARK) marks.push(mark);
    };
    const { before, action } = this.recording;
    action.steps.forEach((step, index) => {
      const last = index === 0 ? before.view : action.steps[index - 1];
      for (const { id, tile, stopped, cone } of step.own) {
        if (stopped) show(index, { tile, text: "stopped", color: "#ffb35c" });
        const was = last.own.find((other) => other.id === id)?.cone;
        if (cone?.armed && !was?.armed) {
          const color = squadColor(id === before.you);
          show(index, { tile, text: "armed", color });
        }
      }
      for (const shot of step.shots) {
        const { from, to, hit, pct } = shot;
        const fired = index + FIRE;
        if (to) {
          const text =
            (hit ? "HIT" : "miss") + (pct === null ? "" : ` ${pct}%`);
          const color = hit ? "#ff5c5c" : "#d5dae3";
          show(fired + travelOf(shot), { tile: to, text, color });
        } else if (from) {
          show(fired, { tile: from, text: "fires", color: "#ffe14d" });
        }
      }
    });
    return marks;
  }
}

// Who takes part

function squadOf({ before, action }: Recording): Actor[] {
  return before.view.own
    .filter(({ alive }) => alive)
    .map((first) => {
      const { id, tile, facing, cone } = first;
      const actor = newActor({ ...first, side: before.view.side });
      if (cone) {
        actor.aims.set(-1, aimAt(tile, facing, cone.target, cone.armed));
      }

      let place = tile;
      for (const [index, step] of action.steps.entries()) {
        const own = step.own.find((other) => other.id === id);
        if (!own || actor.dies !== null) break;
        const { did, path, stopped } = own;
        if (stopped && path.length === 0) {
          const walking = actor.track.isWalkingAt(index);
          actor.stopped.push({ at: index, walking });
        }
        for (const next of path) {
          actor.track.go(place, next, index, index + 1);
          place = next;
        }
        turnAt(actor, own.facing, index, path.length > 0);
        if (did === "open") actor.opened.push(index);

        // Whoever fires turns to whom it fires at, and then back to its cone.
        const shot = step.shots.find(({ shooter }) => shooter === id);
        const target = shot?.to ?? own.cone?.target;
        if (target) {
          const armed = did === "armed";
          actor.aims.set(index, aimAt(own.tile, own.facing, target, armed));
        } else if (!own.alive) {
          // Until the shot lands.
          const held = actor.aims.get(index - 1);
          if (held) actor.aims.set(index, held);
        }
        takePart(actor, step, index, own.health);
      }
      return actor;
    });
}

function enemiesOf({ before, action }: Recording): Actor[] {
  const actors: Actor[] = [];
  const inSight = new Map<number, Actor>();
  for (const enemy of before.view.enemies) {
    const actor = newActor(enemy);
    actor.seen.push({ at: 0, tile: enemy.tile });
    inSight.set(enemy.id, actor);
    actors.push(actor);
  }

  for (const [index, step] of action.steps.entries()) {
    for (const enemy of step.enemies) {
      const { id, tile, facing, from, health } = enemy;
      let actor = inSight.get(id);
      if (!actor || !from) {
        actor = newActor(enemy);
        actor.enters = index;
        inSight.set(id, actor);
        actors.push(actor);
      }
      const moved = from !== null && from.join() !== tile.join();
      if (moved) actor.track.go(from, tile, index, index + 1);
      turnAt(actor, facing, index, moved);
      actor.seen.push({ at: index + (from ? 1 : 0.5), tile });

      const shot = step.shots.find(({ shooter }) => shooter === id);
      if (shot) {
        const target = shot.to ?? [tile[0] + facing[0], tile[1] + facing[1]];
        actor.aims.set(index, aimAt(tile, facing, target, true));
      } else if (!moved) {
        // Whoever fired and did not move since still has its gun up.
        const held = actor.aims.get(index - 1);
        if (held) actor.aims.set(index, held);
      }
      takePart(actor, step, index, health);
    }
    for (const [id, actor] of inSight) {
      if (step.enemies.some((enemy) => enemy.id === id)) continue;
      if (actor.dies === null) actor.leaves = index;
      inSight.delete(id);
    }
  }
  return actors;
}

function newActor({
  id,
  side,
  tile,
  facing,
  health,
  gun,
}: Omit<Enemy, "from">): Actor {
  return {
    id,
    side,
    facing,
    gun,
    track: new Track(tile, facing),
    enters: null,
    leaves: null,
    dies: null,
    aims: new Map(),
    health: [{ at: 0, left: health }],
    hits: [],
    fired: [],
    opened: [],
    stopped: [],
    seen: [],
  };
}

/** Whoever moved looks the way it went by then, as a rule. */
function turnAt(
  { track }: Actor,
  facing: Direction,
  index: number,
  moved: boolean,
): void {
  const [start, over] = moved ? [index + 0.7, 0.3] : [index, 0.5];
  track.turn(headingOf(facing), start, over);
}

/** What the shots of a step mean for somebody. */
function takePart(
  actor: Actor,
  step: StepView,
  index: number,
  health: number,
): void {
  const { id } = actor;
  if (step.shots.some(({ shooter }) => shooter === id)) {
    actor.fired.push(index + FIRE);
  }
  const at = hitAt(step, index, id);
  const before = actor.health.at(-1)?.left ?? health;
  if (health < before) actor.hits.push(at);
  if (health !== before) actor.health.push({ at, left: health });
  if (step.deaths.some((death) => death.id === id)) actor.dies = at;
}

// Times

function travelOf({ from, to }: Shot): number {
  if (!from || !to) return TRAVEL;
  return TRAVEL + TRAVEL_TILE * Math.hypot(to[0] - from[0], to[1] - from[1]);
}

/** When the first shot of a step that hits somebody lands. */
function hitAt({ shots }: StepView, index: number, id: number): number {
  const landed = shots
    .filter(({ target, hit }) => target === id && hit)
    .map((shot) => index + FIRE + travelOf(shot));
  return landed.length > 0 ? Math.min(...landed) : index + HURT;
}

// How somebody is at a time

function aimOf({ aims }: Actor, time: number): Aim {
  const index = Math.floor(time);
  const from = aims.get(index - 1) ?? DOWN;
  const to = aims.get(index) ?? DOWN;
  return aimBetween(from, to, smooth((time - index) / AIM));
}

function alphaOf({ enters, leaves }: Actor, time: number): number {
  const into = enters === null ? 1 : smooth((time - enters - 0.15) / 0.35);
  const out = leaves === null ? 0 : smooth((time - leaves + 0.1) / 0.5);
  return Math.min(into, 1 - out);
}

function flashOf({ hits }: Actor, time: number): number {
  return Math.max(
    0,
    ...hits.map((at) => (time < at ? 0 : 1 - (time - at) / FLASH)),
  );
}

function healthOf({ health }: Actor, time: number): number {
  return health.slice(1).reduce((left, change) => {
    const part = smooth((time - change.at) / DRAIN);
    return left + (change.left - left) * part;
  }, health[0].left);
}

/** Whoever is stopped on a walk runs up against what is in the way, and steps back. */
function bumped({ track, stopped }: Actor, time: number): Tile {
  const [x, y] = track.at(time);
  const heading = track.headingAt(time);
  const ahead = stopped.reduce((sum, { at, walking }) => {
    const part = clamp((time - at) / 0.6);
    return walking ? sum + 0.2 * Math.sin(part * Math.PI) : sum;
  }, 0);
  return [x + ahead * Math.sin(heading), y + ahead * Math.cos(heading)];
}

// What is around them

type Before = Pick<StepView, "doors" | "visible"> & {
  own: Pick<StepView["own"][number], "id" | "cone">[];
};

/** A door that was open before anybody looked is not seen to open. */
function doorsOf(step: StepView, last: Before, change: number): SceneDoor[] {
  const seen = new Set(last.visible.map((tile) => tile.join()));
  const closed = new Set(
    last.doors.filter(({ open }) => !open).map(({ tile }) => tile.join()),
  );
  const opening = step.own.some(({ did }) => did === "open");
  return step.doors.map((door) => {
    const key = door.tile.join();
    const swings = door.open && closed.has(key) && (opening || seen.has(key));
    return swings ? { ...door, swing: change } : door;
  });
}

/** The cones of the squad, `into` a step. */
function conesOf(
  step: StepView,
  last: Before,
  into: number,
  you: number | null,
): SceneCone[] {
  return step.own.flatMap(({ id, alive, cone, did }) => {
    const before = last.own.find((other) => other.id === id)?.cone ?? null;
    const color = squadColor(id === you);
    const strength = id === you ? 1 : TEAM_STRENGTH;
    // That of somebody who dies stays until the shot lands.
    const change = smooth((alive ? into : into - HURT) / CHANGE);
    const fires = step.shots.some(({ shooter }) => shooter === id);
    const sinceFired = (into - FIRE) / FIRED;
    const flash = fires && sinceFired >= 0 ? clamp(1 - sinceFired) : 0;
    const stays = cone !== null && before?.target.join() === cone.target.join();
    const shown: SceneCone[] = [];
    if (before && !stays && change < 1) {
      shown.push({
        tiles: before.tiles,
        color,
        armed: before.armed ? 1 : 0,
        alpha: strength * (1 - change),
        flash,
      });
    }
    if (cone) {
      const wasArmed = stays && before?.armed && did !== "arm" ? 1 : 0;
      const part = smooth(into / ARMED);
      shown.push({
        tiles: cone.tiles,
        color,
        armed: wasArmed + ((cone.armed ? 1 : 0) - wasArmed) * part,
        alpha: strength * (stays ? 1 : change),
        flash,
      });
    }
    return shown;
  });
}
