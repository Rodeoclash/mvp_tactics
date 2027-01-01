import { aimAt, aimBetween, blend, DOWN, swell } from "./poses";
import type {
  Aim,
  Mark,
  Motion,
  Pawn,
  Pose,
  Scene,
  SceneCone,
  Way,
} from "./scene";
import { clamp, headingOf, smooth, Track } from "./tracks";
import type {
  GunId,
  OwnCharacter,
  PlanningEvent,
  Preview,
  Reply,
  Tile,
  View,
} from "./wire";

/** In which a figure walks one step of its plan. */
const STEP_MS = 190;
/** Rounds of the run for each tile. */
const RUN_ROUNDS = 0.5;
/** In steps of that length: to turn and to aim, at the end of the way. */
const SETTLE = 1.6;
/** Of a figure that stands where its plan puts it. */
const GHOSTLY = 0.6;

const YOUR_COLOR = "#ffe14d";
const TEAM_COLOR = "#4de1c8";
/** How strongly the cones of the others in the squad are drawn. */
export const TEAM_STRENGTH = 0.55;
const SEES_COLOR = "#6fb7ff";

/** What the board shows while nothing is played. */
export interface Planned {
  planning: PlanningEvent;
  view: View;
  /** Null outside the planning phase. */
  plans: {
    /** Of the draft that the server took. */
    own: Preview | null;
    /** What a click on the tile under the mouse would do. */
    probe: { tile: Tile; reply: Reply } | null;
    team: Map<number, Preview>;
    /** The step that is pointed at in the panel. */
    step: number | null;
  } | null;
  hover: Tile | null;
}

/**
 * Draws the squad's plans. Whoever has a move in its plan walks it at once and stays where it
 * ends, as a ghost of itself. A changed way is walked again from its beginning.
 */
export class Plans {
  private readonly walks = new Map<number, Walk>();

  scene(planned: Planned, now: number): Scene {
    const { planning, view, plans, hover } = planned;
    const scene = sceneOf(view, planning);
    const previews = new Map(plans?.team);
    if (plans?.own && planning.you !== null) {
      previews.set(planning.you, plans.own);
    }

    for (const id of this.walks.keys()) {
      if (!previews.has(id)) this.walks.delete(id);
    }
    for (const character of view.own) {
      if (!character.alive) continue;
      const { id } = character;
      const preview = previews.get(id);
      const you = id === planning.you;
      if (preview) {
        const walk = this.walkOf(character, preview, view.turn, now);
        scene.pawns = scene.pawns.map((pawn) =>
          pawn.id === id ? walk.put(pawn, now) : pawn,
        );
        if (walk.isMoving(now)) scene.playing = true;
        scene.ways.push(...wayOf(preview, you ? "own" : "team"));
      }
      const cone = coneOf(
        character,
        preview,
        planning.constants.steps_per_turn,
        you ? (plans?.step ?? null) : null,
      );
      if (!cone) continue;
      const { tiles, armed, text } = cone;
      const color = squadColor(you);
      const alpha = you ? 1 : TEAM_STRENGTH;
      scene.cones.push({ tiles, color, armed, alpha, flash: 0 });
      scene.marks.push({
        tile: preview?.end.tile ?? character.tile,
        text,
        color,
      });
    }

    if (!plans) return scene;
    scene.hover = hover;
    const { own, probe, step } = plans;
    scene.spot = own?.steps.find((other) => other.step === step)?.tile ?? null;
    addProbe(scene, planned);
    const shown = shownOf(own, probe?.reply);
    if (shown) {
      const { sees } = shown.end;
      scene.tints.push({ tiles: sees, color: SEES_COLOR, alpha: 0.16 });
      scene.marks.push(...chancesOf(shown, view, hover));
    }
    return scene;
  }

  private walkOf(
    character: OwnCharacter,
    preview: Preview,
    turn: number,
    now: number,
  ): Walk {
    const { id } = character;
    const way = JSON.stringify([turn, preview.start, preview.move?.path]);
    const known = this.walks.get(id);
    if (known?.way === way) {
      known.leave(preview, character, now);
      return known;
    }
    const walk = new Walk(way, preview, character, now);
    this.walks.set(id, walk);
    return walk;
  }
}

/** The way of one plan, as a figure walks it. Times are in steps. */
class Walk {
  private readonly track: Track;
  private readonly opened: number[] = [];
  private readonly arrives: number;
  private readonly first: Tile;
  /** How the plan leaves the character, and since when it goes there. */
  private end = "";
  private aimed = { from: DOWN, to: DOWN, at: 0 };

  constructor(
    readonly way: string,
    preview: Preview,
    character: OwnCharacter,
    private readonly startedAt: number,
  ) {
    const { start, move, steps } = preview;
    this.first = start.tile;
    this.track = new Track(start.tile, start.facing);
    this.arrives = move?.steps ?? 0;
    let place = start.tile;
    for (const { step, action, tile } of steps.slice(0, this.arrives)) {
      if (action === "open") this.opened.push(step - 1);
      if (action !== "move") continue;
      this.track.go(place, tile, step - 1, step);
      place = tile;
    }
    this.leave(preview, character, startedAt);
    // Whoever does not walk stands there like that from the first picture on.
    if (this.arrives === 0) this.aimed = { ...this.aimed, at: -SETTLE };
  }

  /** The aim of a plan can change while its way stays. */
  leave({ cone, end }: Preview, { cone: up }: OwnCharacter, now: number): void {
    const key = JSON.stringify([end.tile, end.facing, cone?.target]);
    if (key === this.end) return;
    this.end = key;
    const at = Math.max(this.arrives, this.time(now));
    const armed = cone?.kept === true && up?.armed === true;
    this.aimed = {
      from: this.aimOf(at),
      to: cone ? aimAt(end.tile, end.facing, cone.target, armed) : DOWN,
      at,
    };
    this.track.turn(headingOf(end.facing), at, SETTLE);
  }

  isMoving(now: number): boolean {
    return this.time(now) < Math.max(this.arrives, this.aimed.at) + SETTLE;
  }

  put(pawn: Pawn, now: number): Pawn {
    const time = this.time(now);
    const at = this.track.at(time);
    const walks = this.arrives > 0;
    return {
      ...pawn,
      at,
      motion: this.motionAt(time, walks ? GHOSTLY : 1),
      ...(walks && { really: this.first }),
    };
  }

  private motionAt(time: number, alpha: number): Motion {
    const { track } = this;
    const aim = this.aimOf(time);
    const poses: Pose[] = [{ clip: "Idle_Gun", part: 0, weight: 1 }];
    blend(poses, "Idle_Gun_Pointing", 0, aim.weight);
    const rounds = (track.walkedAt(time) * RUN_ROUNDS) % 1;
    blend(poses, "Run", rounds, track.paceAt(time));
    for (const at of this.opened) {
      blend(poses, "Interact", clamp(time - at), swell(time - at, 0.2));
    }
    const heading = track.headingAt(time);
    return { heading, twist: aim.twist, poses, alpha, flash: 0 };
  }

  private aimOf(time: number): Aim {
    const { from, to, at } = this.aimed;
    return aimBetween(from, to, smooth((time - at) / SETTLE));
  }

  private time(now: number): number {
    return Math.max(0, now - this.startedAt) / STEP_MS;
  }
}

export function nameOf(planning: PlanningEvent, id: number): string {
  return planning.names[String(id)] ?? `#${id}`;
}

/** With the gun that it carries. */
export function enemyName(
  planning: PlanningEvent,
  id: number,
  gun: GunId,
): string {
  const name = planning.guns.find((other) => other.id === gun)?.name ?? gun;
  return `${nameOf(planning, id)}, ${name}`;
}

/** Of the cone and the way of somebody of the squad. */
export function squadColor(you: boolean): string {
  return you ? YOUR_COLOR : TEAM_COLOR;
}

/** The one that the plan leaves the character with. A plan that takes one down has another or none. */
function coneOf(
  { cone: up }: OwnCharacter,
  preview: Preview | undefined,
  stepsPerTurn: number,
  step: number | null,
): { tiles: Tile[]; armed: number; text: string } | null {
  const isArmed = up?.armed === true;
  if (!preview) {
    if (!up) return null;
    return {
      tiles: up.tiles,
      armed: isArmed ? 1 : 0,
      text: isArmed ? "armed" : "arming",
    };
  }
  const { cone } = preview;
  if (!cone) return null;
  const { tiles, from_step, kept } = cone;
  const armed = step === null ? kept && isArmed : step >= from_step;
  return {
    tiles,
    armed: armed ? 1 : 0,
    text: kept && isArmed ? "armed" : armedFrom(from_step, stepsPerTurn),
  };
}

function armedFrom(step: number, stepsPerTurn: number): string {
  return step > stepsPerTurn ? "armed next turn" : `armed from step ${step}`;
}

/** What a click would change, beside the plan as it is. */
function addProbe(scene: Scene, { planning, plans }: Planned): void {
  if (!plans?.probe) return;
  const { own, probe } = plans;
  const { tile, reply } = probe;
  if (!reply.ok) {
    // The mouse is still there when the click that made the move is done.
    if (reply.reason === "own_tile") return;
    scene.marks.push({ tile, text: reply.text, color: "#ff8f8f" });
    return;
  }
  const { move, cone } = reply.preview;
  if (move && move.path.join() !== own?.move?.path.join()) {
    scene.ways.push(...wayOf(reply.preview, "offered"));
  }
  const same =
    cone?.target.join() === own?.cone?.target.join() &&
    cone?.tiles.join() === own?.cone?.tiles.join();
  if (!cone || cone.kept || same) return;
  const offered: SceneCone = {
    tiles: cone.tiles,
    color: YOUR_COLOR,
    armed: 0,
    alpha: 0.6,
    flash: 0,
  };
  scene.cones.push(offered);
  const text = armedFrom(cone.from_step, planning.constants.steps_per_turn);
  scene.marks.push({ tile, text, color: YOUR_COLOR });
}

/**
 * Whose sight and chances are shown: those from where the ghost stands. What a click would do
 * counts if it leaves the character there, or if there is no plan yet.
 */
function shownOf(
  own: Preview | null,
  reply: Reply | undefined,
): Preview | null {
  if (!reply?.ok || !own) return own;
  const { preview } = reply;
  const stays = preview.end.tile.join() === own.end.tile.join();
  const empty = !own.move && (!own.cone || own.cone.kept);
  return stays || empty ? preview : own;
}

/** Chances to hit the enemies in sight, and whoever would be under the mouse. */
function chancesOf({ end }: Preview, view: View, hover: Tile | null): Mark[] {
  const tiles = view.enemies.map(({ tile }) => tile);
  if (hover && !tiles.some((tile) => tile.join() === hover.join())) {
    tiles.push(hover);
  }
  return tiles.flatMap((tile) => {
    const chance = end.chances.find(([x, y]) => x === tile[0] && y === tile[1]);
    return chance ? [{ tile, text: `${chance[2]}%`, color: "#ffffff" }] : [];
  });
}

function wayOf({ start, move }: Preview, kind: Way["kind"]): Way[] {
  if (!move || move.path.length === 0) return [];
  const color = squadColor(kind !== "team");
  return [{ tiles: [start.tile, ...move.path], color, kind }];
}

/** The view as it is, without plans. */
function sceneOf(view: View, planning: PlanningEvent): Scene {
  const label = (id: number) => nameOf(planning, id);
  const { side } = view;
  const pawn = ({
    id,
    tile,
    facing,
    health,
    gun,
  }: Omit<OwnCharacter, "alive" | "cone">): Omit<
    Pawn,
    "side" | "label" | "aim"
  > => {
    const you = id === planning.you;
    return { id, at: tile, facing, health, gun, you };
  };
  return {
    map: view.map,
    doors: view.doors,
    visible: view.visible,
    squad: side,
    maxHealth: planning.max_health,
    tints: [],
    cones: [],
    pawns: [
      ...view.own
        .filter(({ alive }) => alive)
        .map((own) => ({
          ...pawn(own),
          side,
          label: label(own.id),
          aim: own.cone
            ? aimAt(own.tile, own.facing, own.cone.target, own.cone.armed)
            : DOWN,
        })),
      ...view.enemies.map((enemy) => ({
        ...pawn(enemy),
        side: enemy.side,
        label: enemyName(planning, enemy.id, enemy.gun),
        aim: DOWN,
      })),
    ],
    bodies: [
      ...view.own
        .filter(({ alive }) => !alive)
        .map(({ id, tile }) => ({ id, side, tile, label: label(id) })),
      ...view.bodies.map((body) => ({ ...body, label: label(body.id) })),
    ],
    ghosts: view.ghosts.map((ghost) => ({
      ...ghost,
      label: enemyName(planning, ghost.id, ghost.gun),
    })),
    trails: view.trails,
    ways: [],
    shots: [],
    marks: [],
    hover: null,
    spot: null,
  };
}
