import type { Strip, StripCell } from "./panel";
import type { Mark, Pawn, Scene } from "./scene";
import type {
  ActionEvent,
  PlanningEvent,
  Preview,
  StepView,
  Tile,
} from "./wire";

/** Part of a step in which characters move. Shots, and what they do, take the rest. */
const MOVING = 0.6;

/**
 * An action phase, and the planning phase before it, which has the map, the names, and the
 * preview of the plan that was played.
 */
export interface Recording {
  before: PlanningEvent;
  action: ActionEvent;
}

/** A recording that is being played, or has been played to its end. */
export class Playback {
  constructor(
    readonly recording: Recording,
    readonly isReplay: boolean,
    private readonly startedAt: number,
  ) {}

  isOver(now: number): boolean {
    const { steps, step_ms } = this.recording.action;
    return now - this.startedAt >= steps.length * step_ms;
  }

  /** Index of the step that is shown. It stays at the last one. */
  index(now: number): number {
    const { steps, step_ms } = this.recording.action;
    const index = Math.floor((now - this.startedAt) / step_ms);
    return Math.max(0, Math.min(index, steps.length - 1));
  }

  scene(now: number): Scene {
    const { before, action } = this.recording;
    const index = this.index(now);
    const step = action.steps[index];
    const over = this.isOver(now);
    const elapsed = (now - this.startedAt) / action.step_ms - index;
    const progress = over ? 1 : Math.max(0, elapsed);
    const settled = progress >= MOVING;
    const moved = Math.min(1, progress / MOVING);

    const last = index === 0 ? before.view : action.steps[index - 1];
    const healthBefore = new Map(
      [...last.own, ...last.enemies].map(({ id, health }) => [id, health]),
    );
    const dying = new Set(step.deaths.map(({ id }) => id));
    const label = (id: number) => nameOf(before, id);

    const pawns: Pawn[] = [];
    const bodies: Scene["bodies"] = [];
    const marks: Mark[] = [];

    const walk = (way: Tile[]): Pick<Pawn, "at" | "walked"> => ({
      at: along(way, moved),
      walked: way.length > 1 && !settled ? moved * (way.length - 1) : null,
    });

    for (const own of step.own) {
      const { id, tile, facing } = own;
      const side = before.view.side;
      if (!own.alive && (settled || !dying.has(id))) {
        bodies.push({ id, side, tile, label: label(id) });
        continue;
      }
      const from = last.own.find((other) => other.id === id)?.tile ?? tile;
      pawns.push({
        id,
        side,
        ...walk([from, ...own.path]),
        facing,
        label: label(id),
        health: settled ? own.health : (healthBefore.get(id) ?? own.health),
        you: id === before.you,
      });
      if (own.stopped) marks.push({ tile, text: "stopped", color: "#ffb35c" });
    }

    for (const enemy of step.enemies) {
      const { id, side, tile, facing, from } = enemy;
      if (settled && dying.has(id)) continue;
      pawns.push({
        id,
        side,
        ...walk(from && from.join() !== tile.join() ? [from, tile] : [tile]),
        facing,
        label: label(id),
        health: settled ? enemy.health : (healthBefore.get(id) ?? enemy.health),
        you: false,
      });
    }

    for (const body of step.bodies) {
      if (settled || !dying.has(body.id)) {
        bodies.push({ ...body, label: label(body.id) });
      }
    }
    if (settled) {
      for (const { tile } of step.deaths) {
        marks.push({ tile, text: "DEAD", color: "#ff5c5c" });
      }
    }

    return {
      map: before.view.map,
      doors: step.doors,
      visible: step.visible,
      squad: before.view.side,
      maxHealth: before.max_health,
      tints: step.own.flatMap(({ id, cone }) =>
        cone ? [coneTint(cone.tiles, id === before.you, true)] : [],
      ),
      pawns,
      stands: [],
      bodies,
      ghosts: step.ghosts.map((ghost) => ({
        ...ghost,
        label: label(ghost.id),
      })),
      trails: [],
      ways: [],
      shots: settled && !over ? step.shots : [],
      marks,
      hover: null,
      spot: null,
    };
  }

  /** What one's own character did, with the step that is playing marked. */
  strip(now: number): Strip {
    const { before, action } = this.recording;
    const playing = this.index(now);
    const over = this.isOver(now);
    return {
      start: [`Turn ${action.turn}`, this.isReplay ? "replay" : "action"],
      cells: action.steps.map((step, index) =>
        // What is still to come is shown as planned, to give nothing away.
        index > playing
          ? plannedCell(step.step, before.preview)
          : playedCell(step, before.you, index === playing && !over),
      ),
      end: [],
    };
  }
}

export function nameOf(planning: PlanningEvent, id: number): string {
  return planning.names[String(id)] ?? `#${id}`;
}

export function coneTint(
  tiles: Tile[],
  yours: boolean,
  bright: boolean,
): Scene["tints"][number] {
  return {
    tiles,
    color: yours ? "#ffe14d" : "#4de1c8",
    alpha: bright ? 0.35 : 0.13,
  };
}

function plannedCell(number: number, preview: Preview | null): StripCell {
  const planned = preview?.steps.find(({ step }) => step === number);
  return {
    step: number,
    action: planned ? actionText(planned.action, planned.width) : "",
    order: null,
    tentative: false,
    points: null,
    bank: null,
    cones: [],
    playing: false,
  };
}

function playedCell(
  step: StepView,
  you: number | null,
  playing: boolean,
): StripCell {
  const own = step.own.find(({ id }) => id === you);
  const cell = { step: step.step, order: null, tentative: false, playing };
  const killed = step.deaths.some(({ id }) => id === you);
  if (!own || (!own.alive && !killed)) {
    return { ...cell, action: "Dead", points: null, bank: null, cones: [] };
  }
  const { did, points, bank, cone } = own;
  const fate = killed ? ", killed" : own.stopped ? ", stopped" : "";
  const action = actionText(did.action, did.width) + fate;
  const cones = cone ? [{ label: cone.width, armed: true }] : [];
  return { ...cell, action, points, bank, cones };
}

export function actionText(
  action: StepView["own"][number]["did"]["action"],
  width: string | null,
): string {
  switch (action) {
    case "move":
      return "Move";
    case "open":
      return "Open door";
    case "sprint":
      return "Sprint";
    case "wait":
      return "Wait";
    case "face":
      return "Face";
    case "overwatch":
      return `Set up ${width}`;
    case "shot":
      return "Shoot";
  }
}

/** The point at a part of a way, which is walked at an even pace. */
function along(way: Tile[], part: number): Tile {
  const at = part * (way.length - 1);
  const index = Math.min(Math.floor(at), way.length - 2);
  if (index < 0) return way[0];
  const [x1, y1] = way[index];
  const [x2, y2] = way[index + 1];
  const rest = at - index;
  return [x1 + (x2 - x1) * rest, y1 + (y2 - y1) * rest];
}
