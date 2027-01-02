import { AIM, aimAt, DOWN, stance } from "./poses";
import type { Aim, Mark, Motion, Pawn, Scene, SceneCone, Way } from "./scene";
import { clamp, headingOf, shortWay, smooth, Track } from "./tracks";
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

/** Between the end of the turn and its next beginning. */
const REST = 1;
/** At the end of the rest, to go back to how the turn begins. */
const BACK = 0.4;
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
    /** The step that is pointed at in the panel. The plans stand still at it. */
    step: number | null;
  } | null;
  hover: Tile | null;
}

/**
 * Draws the squad's plans. All of them play again and again, in step with each other. Whoever
 * has a move walks it as a ghost of itself. A change of the player's own plan begins anew.
 */
export class Plans {
  private readonly acts = new WeakMap<Preview, Act>();
  private own = "";
  private startedAt = 0;

  scene(planned: Planned, now: number): Scene {
    const { planning, view, plans, hover } = planned;
    const scene = sceneOf(view, planning);
    if (!plans) {
      for (const { id, alive, tile, cone } of view.own) {
        if (!alive || !cone) continue;
        const { tiles, progress, armed } = cone;
        const you = id === planning.you;
        const look = { filled: progress, armed: armed ? 1 : 0 };
        scene.cones.push({ ...coneLook(you), from: tile, tiles, ...look });
      }
      return scene;
    }

    const { own, probe, step } = plans;
    const previews = new Map(plans.team);
    if (own && planning.you !== null) previews.set(planning.you, own);
    const time = this.timeOf(planned, now);
    const turn = planning.constants.steps_per_turn;

    for (const [id, preview] of previews) {
      const act = this.actOf(preview, turn);
      const you = id === planning.you;
      scene.pawns = scene.pawns.map((pawn) =>
        pawn.id === id ? act.put(pawn, time) : pawn,
      );
      if (act.changes && step === null) scene.playing = true;
      scene.ways.push(...wayOf(preview, you ? "own" : "team"));
      const { cone, end } = preview;
      if (!cone) continue;
      scene.cones.push({
        ...coneLook(you),
        from: end.tile,
        tiles: cone.tiles,
        ...act.coneAt(time),
      });
    }

    scene.hover = hover;
    scene.spot = own?.steps.find((other) => other.step === step)?.tile ?? null;
    scene.sounds = [
      ...new Map(view.heard.map(({ tile }) => [tile.join(), tile])).values(),
    ].map((tile) => ({ tile, spread: null }));
    addProbe(scene, planned);
    const shown = shownOf(own, probe?.reply);
    if (shown) {
      const { sees } = shown.end;
      scene.tints.push({ tiles: sees, color: SEES_COLOR, alpha: 0.16 });
      scene.marks.push(...chancesOf(shown, view, hover));
    }
    return scene;
  }

  private timeOf({ planning, view, plans }: Planned, now: number): number {
    const { move, cone } = plans?.own ?? {};
    const own = JSON.stringify([view.turn, move?.path, cone?.target]);
    if (own !== this.own) {
      this.own = own;
      this.startedAt = now;
    }
    if (plans && plans.step !== null) return plans.step - MOMENT;
    const round = planning.constants.steps_per_turn + REST;
    return ((now - this.startedAt) / planning.step_ms) % round;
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
  /** Whether there is anything to see in it. */
  readonly changes: boolean;
  private readonly track: Track;
  private readonly opened: number[] = [];
  /** When the move ends, and when the cone is armed. */
  private readonly arrives: number;
  private readonly armed: number;
  private readonly aim: Aim;

  constructor(
    private readonly preview: Preview,
    private readonly turn: number,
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
    this.changes = this.arrives > 0 || (cone !== null && this.armed > 0);
  }

  put(pawn: Pawn, time: number): Pawn {
    const { track, preview, opened } = this;
    const { start, cone } = preview;
    const walks = this.arrives > 0;
    const back = this.backAt(time);
    const turned = cone?.kept
      ? 1
      : smooth((time - this.arrives) / AIM) * (1 - back);
    const aim = {
      weight: this.aim.weight * this.armedAt(time, AIM),
      twist: this.aim.twist * turned,
    };
    const heading = track.headingAt(time);
    const motion: Motion = {
      heading: heading + shortWay(headingOf(start.facing) - heading) * back,
      twist: aim.twist,
      poses: stance(track, opened, aim, time, 0),
      // A walk begins anew at another place than it ends, so the figure comes and goes.
      alpha: walks ? GHOSTLY * smooth(time / BACK) * (1 - back) : 1,
      flash: 0,
    };
    const at = track.at(time);
    return { ...pawn, at, motion, ...(walks && { really: start.tile }) };
  }

  coneAt(time: number): Pick<SceneCone, "filled" | "armed"> {
    const { arm } = this.preview.gun;
    const filled = clamp((time - this.armed + arm) / arm);
    const fades = this.changes ? 1 - this.backAt(time) : 1;
    return { filled: filled * fades, armed: this.armedAt(time, ARMED) };
  }

  /** From 0 to 1, in the time that it takes to show. */
  private armedAt(time: number, over: number): number {
    if (this.armed <= 0) return 1;
    return smooth((time - this.armed) / over) * (1 - this.backAt(time));
  }

  /** How far it has gone back to the beginning. */
  private backAt(time: number): number {
    return smooth((time - this.turn - REST + BACK) / BACK);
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

function coneLook(
  you: boolean,
): Pick<SceneCone, "color" | "alpha" | "flash" | "offered"> {
  const alpha = you ? 1 : TEAM_STRENGTH;
  return { color: squadColor(you), alpha, flash: 0, offered: false };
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
    color: YOUR_COLOR,
    filled: 0,
    armed: 0,
    alpha: 0.6,
    flash: 0,
    offered: true,
  });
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
    shots: [],
    sounds: [],
    marks: [],
    hover: null,
    spot: null,
  };
}
