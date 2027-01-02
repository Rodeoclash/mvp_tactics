// The shapes of docs/wire.md, section 3.

export type Tile = [number, number];
/** Each of them -1, 0, or 1, and never both 0. */
export type Direction = [number, number];
export type Squad = "a" | "b" | "c" | "d";
export type Side = Squad | "hostile";
export type Kind = "player" | "bot" | "patrol" | "hunter";

export type GunId = "shotgun" | "smg" | "rifle";

export interface Gun {
  id: GunId;
  name: string;
  cone: "narrow" | "medium" | "wide";
  range: number;
  /** Steps that it takes to come up, and from one shot to the next. */
  arm: number;
  cycle: number;
  damage: number;
  /** Tiles away that a shot is heard. */
  loud: number;
}

/** Without either, a cone that is up stays up. */
export interface Draft {
  move: Tile | null;
  aim: Tile | null;
}

/** What somebody does in a step. */
export type Action = "move" | "open" | "arm" | "armed" | "idle";

export interface PreviewStep {
  step: number;
  action: Action;
  /** After the step. */
  tile: Tile;
  facing: Direction;
}

export interface PreviewCone {
  target: Tile;
  /** From where the plan leaves the character. */
  tiles: Tile[];
  /** The first step in which it is armed. Past the last one, it is so in a later turn. */
  from_step: number;
  /** Whether it is the one that was up before. */
  kept: boolean;
  /** Whether no aim was given, and the move aims ahead. */
  ahead: boolean;
}

export interface Preview {
  start: { tile: Tile; facing: Direction };
  gun: Gun;
  /** `path` has the tiles entered, and `steps` counts those for doors too. */
  move: { path: Tile[]; steps: number; complete: boolean } | null;
  /** One for every step of the turn. */
  steps: PreviewStep[];
  cone: PreviewCone | null;
  /** How often it could fire in this turn at most. */
  shots: number;
  end: {
    tile: Tile;
    facing: Direction;
    sees: Tile[];
    /** Of tiles in the cone only. */
    chances: [number, number, number][];
  };
}

export interface Cone {
  target: Tile;
  tiles: Tile[];
  armed: boolean;
  /** How far it has armed, from 0 to 1. In a step view, as the step leaves it. */
  progress: number;
}

export interface Body {
  id: number;
  kind: Kind;
  side: Side;
  tile: Tile;
}

export interface Ghost extends Body {
  facing: Direction;
  gun: GunId;
  turn: number;
}

export interface Door {
  tile: Tile;
  open: boolean;
}

export interface Glass {
  tile: Tile;
  broken: boolean;
}

export interface TileType {
  /** In quarters of a level. */
  height: number;
  colour: string;
  /** Of its file in `/models/office`. Null is a plain box. */
  model: string | null;
  walk: boolean;
  see: boolean;
  cover: boolean;
  /** Glass: it stops shots until one breaks it. */
  breaks: boolean;
}

export interface GameMap {
  width: number;
  height: number;
  /** The rows of each level, the lowest level first. */
  levels: string[][];
  /** What each character of the rows stands for: names of types. */
  palette: Record<
    string,
    {
      terrain: string;
      object: string | null;
      /** Quarter turns of the object, clockwise seen from above. */
      turn: number;
    }
  >;
  types: Record<string, TileType>;
}

export interface OwnCharacter {
  id: number;
  kind: Kind;
  tile: Tile;
  facing: Direction;
  health: number;
  alive: boolean;
  gun: GunId;
  cone: Cone | null;
}

export interface Enemy extends Body {
  facing: Direction;
  health: number;
  gun: GunId;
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
  /** Shots of the last two turns whose shooter was not seen, and the turn of each. */
  heard: { tile: Tile; step: number; turn: number }[];
  glass: Glass[];
  doors: Door[];
  visible: Tile[];
}

export interface Shot {
  from: Tile | null;
  shooter: number | null;
  /** Null if the shooter was not seen. */
  gun: GunId | null;
  to: Tile | null;
  target: number | null;
  hit: boolean | null;
  pct: number | null;
  /** The pane that it broke, and went no further than. */
  broke: Tile | null;
}

export interface StepView {
  step: number;
  own: (OwnCharacter & {
    did: Action;
    /** The tile entered, if one was. */
    path: Tile[];
    stopped: boolean;
  })[];
  enemies: (Enemy & { from: Tile | null })[];
  shots: Shot[];
  heard: { tile: Tile }[];
  glass: Glass[];
  deaths: Omit<Body, "kind">[];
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
  /** For texts only. */
  constants: {
    steps_per_turn: number;
    move_max: number;
    sight_arc_deg: number;
    sight_range: number;
  };
  guns: Gun[];
  view: View;
  draft: Draft | null;
  preview: Preview | null;
  team: { id: number; preview: Preview }[];
  ready: number[];
  seconds_left: number | null;
  /** Milliseconds for a step of the playback. */
  step_ms: number;
  /** Every tile that a move can end on in this turn. */
  reach: Tile[];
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
