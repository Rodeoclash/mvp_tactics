import type {
  Body,
  Direction,
  Door,
  GameMap,
  Ghost,
  Shot,
  Side,
  Tile,
} from "./wire";

export type Clip =
  | "Idle_Gun"
  | "Walk"
  | "Run"
  | "Idle_Gun_Pointing"
  | "Idle_Gun_Shoot"
  | "HitRecieve"
  | "Interact"
  | "Death";

/** A clip of the model at a part of its length, and how much of it is in the mix. */
export interface Pose {
  clip: Clip;
  part: number;
  weight: number;
}

/** How a character is drawn in the middle of an action phase. Angles are in radians. */
export interface Motion {
  heading: number;
  /** Of the body, away from the heading, to aim. */
  twist: number;
  poses: Pose[];
  /** 0 is out of sight. */
  alpha: number;
  /** Of a hit, from 0 to 1. */
  flash: number;
}

export interface Pawn {
  id: number;
  side: Side;
  /** In tiles. Between two of them while moving. */
  at: Tile;
  facing: Direction;
  label: string;
  health: number;
  you: boolean;
  /** What its cone points at. */
  aim: Tile | null;
  /** If it does not just stand there. */
  motion?: Motion;
}

export interface SceneBody extends Body {
  label: string;
  /** While it falls, and after that as it fell. */
  fall?: { at: Tile; heading: number; part: number; flash: number };
}

/** An open door without `swing` is wide open. */
export interface SceneDoor extends Door {
  swing?: number;
}

/** A shot on its way, or just landed. Times are in steps. */
export interface Flight extends Shot {
  /** Since it was fired. */
  age: number;
  /** From the muzzle to the tile. */
  travel: number;
}

/** Where a plan puts a character. */
export interface Stand {
  /** Of the character. */
  id: number;
  tile: Tile;
  facing: Direction;
  color: string;
  /** Whether that is another tile than the one it stands on now. */
  moved: boolean;
  /** Whose plan it is, if it is not one's own. */
  label?: string;
}

export interface Tint {
  tiles: Tile[];
  color: string;
  alpha: number;
}

export interface Way {
  /** The tile it starts from, and then every tile entered. */
  tiles: Tile[];
  /** The step in which each of `tiles` is entered, the first one left out. */
  steps: number[];
  color: string;
  strong: boolean;
}

export interface Mark {
  tile: Tile;
  text: string;
  color: string;
}

/** All that one picture of the board shows. */
export interface Scene {
  map: GameMap;
  doors: SceneDoor[];
  visible: Tile[];
  /** What was in sight a moment ago, and how far its light has gone, from 0 to 1. */
  fading?: { tiles: Tile[]; part: number };
  squad: Side;
  maxHealth: number;
  /** Later ones lie over earlier ones. */
  tints: Tint[];
  pawns: Pawn[];
  stands: Stand[];
  bodies: SceneBody[];
  ghosts: (Ghost & { label: string })[];
  /** The ways of enemies, as far as they were seen. Pieces are never joined. */
  trails: { side: Side; pieces: Tile[][] }[];
  ways: Way[];
  shots: Flight[];
  marks: Mark[];
  /** The tile under the mouse. */
  hover: Tile | null;
  /** Where the character is at the step that is pointed at in the panel. */
  spot: Tile | null;
  /** Whom the view goes after if they leave it. */
  follow?: Tile | null;
  /** More pictures have to follow, though nothing new comes from the server. */
  playing?: boolean;
}

export const BACKGROUND = "#14171c";
export const SIDE_COLORS: Record<Side, string> = {
  a: "#4d9bf0",
  b: "#f0a13c",
  hostile: "#e5484d",
};

/** In tiles. The height of a type is given in quarters of it. */
export const LEVEL_HEIGHT = 1.4;
export const FIGURE_HEIGHT = 1.15;

/** The tiles of some list, for asking whether one is among them. */
export function tileSet(map: GameMap, tiles: Tile[]): Set<number> {
  return new Set(tiles.map(([x, y]) => y * map.width + x));
}
