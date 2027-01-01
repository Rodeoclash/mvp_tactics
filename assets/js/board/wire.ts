// The shapes of docs/wire.md, section 3.

export type Tile = [number, number];
export type Width = "narrow" | "medium" | "wide";
export type Side = "a" | "b" | "hostile";

export type Order =
  | ["go", Tile]
  | ["sprint", Tile]
  | ["wait"]
  | ["overwatch", Tile, Width]
  | ["shot", Tile];

export interface Draft {
  hold: boolean;
  orders: Order[];
}

export type Action = "move" | "open" | "sprint" | "wait" | "overwatch" | "shot";

export interface PreviewStep {
  step: number;
  action: Action;
  target: Tile | null;
  width: Width | null;
  order: number | null;
  tile: Tile;
  points: number;
  bank: number;
  path: Tile[];
  hit_pct: number | null;
}

export interface PreviewCone {
  target: Tile;
  width: Width;
  from_step: number;
  to_step: number | null;
  tiles: Tile[];
}

export interface Preview {
  start: { tile: Tile; points: number; bank: number };
  upkeep: number;
  steps: PreviewStep[];
  orders: { steps: number; complete: boolean }[];
  banks: number;
  cones: PreviewCone[];
  end: { tile: Tile; chances: [number, number, number][] };
}

export interface Cone {
  target: Tile;
  width: Width;
  tiles: Tile[];
}

export interface Body {
  id: number;
  side: Side;
  tile: Tile;
}

export interface Ghost extends Body {
  turn: number;
}

export interface Door {
  tile: Tile;
  open: boolean;
}

export interface GameMap {
  width: number;
  height: number;
  rows: string[];
}

export interface OwnCharacter {
  id: number;
  tile: Tile;
  health: number;
  alive: boolean;
  bank: number;
  cone: Cone | null;
}

export interface Enemy extends Body {
  health: number;
}

export interface View {
  turn: number;
  side: Side;
  map: GameMap;
  own: OwnCharacter[];
  enemies: Enemy[];
  ghosts: Ghost[];
  trails: { id: number; side: Side; pieces: Tile[][] }[];
  bodies: Body[];
  doors: Door[];
  visible: Tile[];
}

export interface Shot {
  from: Tile | null;
  shooter: number | null;
  to: Tile | null;
  target: number | null;
  hit: boolean | null;
  pct: number | null;
}

export interface StepView {
  step: number;
  own: (OwnCharacter & {
    points: number;
    did: { action: Action; target: Tile | null; width: Width | null };
    path: Tile[];
    stopped: boolean;
  })[];
  enemies: (Enemy & { from: Tile | null })[];
  shots: Shot[];
  deaths: Body[];
  ghosts: Ghost[];
  bodies: Body[];
  doors: Door[];
  visible: Tile[];
}

export interface PlanningEvent {
  turn: number;
  max_turns: number;
  max_health: number;
  you: number | null;
  alive: boolean;
  names: Record<string, string>;
  view: View;
  draft: Draft | null;
  preview: Preview | null;
  team: { id: number; preview: Preview }[];
  ready: number[];
  seconds_left: number | null;
}

export interface TeamDraftEvent {
  id: number;
  preview: Preview;
}

export interface ActionEvent {
  turn: number;
  /** Adds to those of the planning phase. */
  names: Record<string, string>;
  steps: StepView[];
  step_ms: number;
}

export interface EndedEvent {
  outcome: "draw" | Side;
  view: View;
}

export interface LockedEvent {
  locked: boolean;
}

export type Reply =
  { ok: true; preview: Preview } | { ok: false; reason: string };
