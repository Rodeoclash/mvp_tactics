import type { Edge } from "./edges";
import { AIM, aimAt, DOWN, stance } from "./poses";
import type {
  Aim,
  Mark,
  Motion,
  Pawn,
  Scene,
  SceneCone,
  Sound,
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

// Times are in steps, as in tracks.ts.

/** That a figure takes to come up as it begins to walk its plan. */
const APPEAR = 0.3;
/** Before the end of a step that is pointed at, so that it is not the next one yet. */
const MOMENT = 0.01;
/** That a cone takes to look armed. */
export const ARMED = 0.3;
/** Of a figure that walks its plan. */
const GHOSTLY = 0.6;

const YOUR_COLOR = "#ffe14d";
const TEAM_COLOR = "#4de1c8";
/** How strongly the cones of the others in the squad are drawn. */
export const TEAM_STRENGTH = 0.55;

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
    /** The step that is pointed at in the panel. The plans stand still at it. */
    step: number | null;
    /** Around what a move can reach, if the next click is one. */
    reach: Edge[];
  } | null;
  hover: Tile | null;
}

/** When somebody began to walk a plan, and when its aim became the one that it has. */
interface Played {
  way: string;
  since: number;
  aim: string;
  aimedSince: number;
}

/**
 * Draws the squad's plans. Each is walked once when its way is new, and then stands as the turn
 * will end. Another aim only arms its cone again. Whoever has a move walks it as a ghost of
 * itself.
 */
export class Plans {
  private readonly acts = new WeakMap<Preview, Act>();
  /** By the id of the character. */
  private readonly played = new Map<number, Played>();

  /** All of them from the beginning. */
  restart(): void {
    this.played.clear();
  }

  scene(planned: Planned, now: number): Scene {
    const { planning, view, plans, hover } = planned;
    const scene = sceneOf(view, planning);
    if (!plans) {
      for (const { id, alive, tile, cone } of view.own) {
        if (!alive || !cone) continue;
        const { tiles, progress, armed } = cone;
        const look = coneLook(id === planning.you, progress);
        const isArmed = armed ? 1 : 0;
        scene.cones.push({ ...look, from: tile, tiles, armed: isArmed });
      }
      return scene;
    }

    const { own, probe, step } = plans;
    const previews = new Map(plans.team);
    if (own && planning.you !== null) previews.set(planning.you, own);
    const turn = planning.constants.steps_per_turn;

    for (const [id, preview] of previews) {
      const act = this.actOf(preview, turn);
      const you = id === planning.you;
      const { since, aimedSince } = this.playedOf(id, preview, view.turn, now);
      const walked = Math.min(turn, (now - since) / planning.step_ms);
      // With a new aim it is back at where the move ends, if it got that far.
      const aimed = Math.min(
        walked,
        act.arrives + (now - aimedSince) / planning.step_ms,
      );
      const moment = step === null ? null : step - MOMENT;
      scene.pawns = scene.pawns.map((pawn) =>
        pawn.id === id
          ? act.put(pawn, moment ?? walked, moment ?? aimed)
          : pawn,
      );
      if (aimed < act.lasts) scene.playing = true;
      scene.ways.push(...wayOf(preview, you ? "own" : "team"));
      const { cone, end } = preview;
      if (!cone) continue;
      const { filled, armed } = act.coneAt(moment ?? aimed);
      const look = coneLook(you, filled);
      const armsInTurn = cone.from_step <= turn;
      const { tiles } = cone;
      scene.cones.push({ ...look, from: end.tile, tiles, armed, armsInTurn });
    }

    scene.reach = plans.reach;
    scene.hover = hover;
    scene.spot = own?.steps.find((other) => other.step === step)?.tile ?? null;
    scene.sounds = soundsOf(view);
    addProbe(scene, planned);
    const shown = shownOf(own, probe?.reply);
    if (shown && hover) scene.marks.push(...chanceAt(hover, shown));
    return scene;
  }

  private playedOf(
    id: number,
    { move, cone }: Preview,
    turn: number,
    now: number,
  ): Played {
    const way = JSON.stringify([turn, move]);
    const aim = JSON.stringify([cone?.target, cone?.from_step]);
    const last = this.played.get(id);
    if (last?.way === way && last.aim === aim) return last;
    const since = last?.way === way ? last.since : now;
    const played = { way, since, aim, aimedSince: now };
    this.played.set(id, played);
    return played;
  }

  private actOf(preview: Preview, turn: number): Act {
    let act = this.acts.get(preview);
    if (!act) {
      act = new Act(preview, turn);
      this.acts.set(preview, act);
    }
    return act;
  }
}

/** One plan, as a figure plays it. */
class Act {
  /** Until when there is anything to see in it. */
  readonly lasts: number;
  private readonly track: Track;
  private readonly opened: number[] = [];
  /** When the move ends, and when the cone is armed. */
  readonly arrives: number;
  private readonly armed: number;
  private readonly aim: Aim;

  constructor(
    private readonly preview: Preview,
    turn: number,
  ) {
    const { start, move, steps, cone, end } = preview;
    this.track = new Track(start.tile, start.facing);
    this.arrives = move?.steps ?? 0;
    let place = start.tile;
    for (const { step, action, tile } of steps.slice(0, this.arrives)) {
      if (action === "open") this.opened.push(step - 1);
      if (action !== "move") continue;
      this.track.go(place, tile, step - 1, step);
      place = tile;
    }
    this.track.turn(headingOf(end.facing), this.arrives, AIM);
    this.armed = cone ? cone.from_step - 1 : Number.POSITIVE_INFINITY;
    // If the move takes the whole turn, the aim begins in the next one.
    const aims = cone !== null && this.arrives < turn;
    this.aim = aims ? aimAt(end.tile, end.facing, cone.target, true) : DOWN;
    const walked = this.arrives > 0 ? this.arrives + AIM : 0;
    const armed = cone && this.armed > 0 ? this.armed + AIM : 0;
    this.lasts = Math.min(turn, Math.max(walked, armed));
  }

  /** `time` is that of the walk, and `aimed` that of the cone. */
  put(pawn: Pawn, time: number, aimed: number): Pawn {
    const { track, preview, opened } = this;
    const { start, cone } = preview;
    const walks = this.arrives > 0;
    const turned = cone?.kept ? 1 : smooth((time - this.arrives) / AIM);
    const aim = {
      weight: this.aim.weight * this.armedAt(aimed, AIM),
      twist: this.aim.twist * turned,
    };
    const motion: Motion = {
      heading: track.headingAt(time),
      twist: aim.twist,
      poses: stance(track, opened, aim, time, 0),
      alpha: walks ? GHOSTLY * smooth(time / APPEAR) : 1,
      flash: 0,
    };
    const at = track.at(time);
    return { ...pawn, at, motion, ...(walks && { really: start.tile }) };
  }

  coneAt(time: number): Pick<SceneCone, "filled" | "armed"> {
    const { arm } = this.preview.gun;
    const filled = clamp((time - this.armed + arm) / arm);
    return { filled, armed: this.armedAt(time, ARMED) };
  }

  /** From 0 to 1, in the time that it takes to show. */
  private armedAt(time: number, over: number): number {
    return this.armed <= 0 ? 1 : smooth((time - this.armed) / over);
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
function squadColor(you: boolean): string {
  return you ? YOUR_COLOR : TEAM_COLOR;
}

/** Those of the others in the squad are outlines only. */
export function coneLook(
  you: boolean,
  filled: number,
): Pick<
  SceneCone,
  "color" | "alpha" | "flash" | "offered" | "filled" | "yours"
> {
  return {
    yours: you,
    color: squadColor(you),
    alpha: you ? 1 : TEAM_STRENGTH,
    flash: 0,
    offered: false,
    filled: you ? filled : 0,
  };
}

/** One for each tile, of the latest shot that was heard from there. */
export function soundsOf({ heard, turn }: View): Sound[] {
  const sounds = new Map<string, Sound>();
  for (const { tile, turn: fired } of heard) {
    const isOld = fired < turn - 1;
    if (isOld && sounds.has(tile.join())) continue;
    sounds.set(tile.join(), { tile, spread: null, isOld });
  }
  return [...sounds.values()];
}

/** What a click would change, beside the plan as it is. What is refused, the pointer shows. */
function addProbe(scene: Scene, { plans }: Planned): void {
  if (!plans?.probe?.reply.ok) return;
  const { own, probe } = plans;
  const { preview } = plans.probe.reply;
  const { move, cone, end } = preview;
  if (move && move.path.join() !== own?.move?.path.join()) {
    scene.ways.push(...wayOf(preview, "offered"));
  }
  const same =
    cone?.target.join() === own?.cone?.target.join() &&
    cone?.tiles.join() === own?.cone?.tiles.join();
  if (!probe || !cone || cone.kept || same) return;
  scene.cones.push({
    from: end.tile,
    tiles: cone.tiles,
    yours: true,
    color: YOUR_COLOR,
    filled: 0,
    armed: 0,
    alpha: 0.6,
    flash: 0,
    offered: true,
  });
}

/**
 * Whose chance is shown: the one from where the ghost stands. What a click would do counts if
 * it leaves the character there, or if there is no plan yet.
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

/** To hit whoever would be there. */
function chanceAt(tile: Tile, { end }: Preview): Mark[] {
  const chance = end.chances.find(([x, y]) => x === tile[0] && y === tile[1]);
  return chance ? [{ tile, text: `${chance[2]}%`, color: "#ffffff" }] : [];
}

function wayOf({ start, move }: Preview, kind: Way["kind"]): Way[] {
  if (!move || move.path.length === 0) return [];
  const color = squadColor(kind !== "team");
  return [{ tiles: [start.tile, ...move.path], color, kind }];
}

/** The view as it is, without plans and cones. */
function sceneOf(view: View, planning: PlanningEvent): Scene {
  const label = (id: number) => nameOf(planning, id);
  const { side } = view;
  const pawn = ({
    id,
    kind,
    tile,
    facing,
    health,
    gun,
  }: Omit<OwnCharacter, "alive" | "cone">): Omit<
    Pawn,
    "side" | "label" | "aim"
  > => {
    const you = id === planning.you;
    return { id, kind, at: tile, facing, health, gun, you };
  };
  return {
    map: view.map,
    turn: view.turn,
    doors: view.doors,
    glass: view.glass,
    visible: view.visible,
    squad: side,
    maxHealth: planning.max_health,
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
        .map(({ id, kind, tile }) => ({
          id,
          kind,
          side,
          tile,
          label: label(id),
        })),
      ...view.bodies.map((body) => ({ ...body, label: label(body.id) })),
    ],
    ghosts: view.ghosts.map((ghost) => ({
      ...ghost,
      label: enemyName(planning, ghost.id, ghost.gun),
    })),
    trails: view.trails,
    ways: [],
    reach: [],
    shots: [],
    sounds: [],
    marks: [],
    hover: null,
    spot: null,
  };
}
