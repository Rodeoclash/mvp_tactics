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

export interface Pawn {
  id: number;
  side: Side;
  /** In tiles. Between two of them while moving. */
  at: Tile;
  facing: Direction;
  label: string;
  health: number;
  you: boolean;
  /** How many tiles it has walked in this step, or null if it stands. */
  walked: number | null;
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
  doors: Door[];
  visible: Tile[];
  squad: Side;
  maxHealth: number;
  /** Later ones lie over earlier ones. */
  tints: Tint[];
  pawns: Pawn[];
  stands: Stand[];
  bodies: (Body & { label: string })[];
  ghosts: (Ghost & { label: string })[];
  trails: { side: Side; pieces: Tile[][] }[];
  ways: Way[];
  shots: Shot[];
  marks: Mark[];
  /** The tile under the mouse. */
  hover: Tile | null;
  /** Where the character is at the step that is pointed at in the strip. */
  spot: Tile | null;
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
