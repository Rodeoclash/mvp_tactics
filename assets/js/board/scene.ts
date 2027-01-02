import type {
  Body,
  Direction,
  Door,
  GameMap,
  Ghost,
  Glass,
  GunId,
  Kind,
  Shot,
  Side,
  Tile,
} from "./wire";

export type Clip =
  | "Idle_Gun"
  | "Walk"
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

/** How much a character aims, from 0 to 1, and how far its body turns from its heading for it. */
export interface Aim {
  weight: number;
  twist: number;
}

export interface Pawn {
  id: number;
  kind: Kind;
  side: Side;
  /** In tiles. Between two of them while moving. */
  at: Tile;
  facing: Direction;
  label: string;
  health: number;
  gun: GunId;
  you: boolean;
  aim: Aim;
  /** If it does not just stand there. */
  motion?: Motion;
  /** Where it really stands, if it is drawn where its plan puts it. */
  really?: Tile;
}

export interface SceneBody extends Body {
  label: string;
  /** While it falls, and after that as it fell. */
  fall?: {
    at: Tile;
    heading: number;
    part: number;
    flash: number;
    gun: GunId;
  };
}

/** An open door without `swing` is wide open. */
export interface SceneDoor extends Door {
  swing?: number;
}

/** A broken pane without `fallen` lies on the floor already. Until then it goes from 0 to 1. */
export interface SceneGlass extends Glass {
  fallen?: number;
}

/** A shot on its way, or just landed. Times are in steps. */
export interface Flight extends Shot {
  /** Since it was fired. */
  age: number;
  /** From the muzzle to the tile. */
  travel: number;
}

export interface SceneCone {
  /** Where whoever aims it stands. */
  from: Tile;
  tiles: Tile[];
  /** From 0, arming, to 1, armed. */
  armed: number;
  /** From 0 to 1: how much of it is there, and how strongly it is drawn. */
  alpha: number;
  /** Of a shot that it fires, from 0 to 1. */
  flash: number;
  /** Whether it is the player's own. */
  yours: boolean;
}

/** What the next click is. Null if there is none to plan. */
export type Layer = "move" | "aim" | null;

/** A shot that was heard and whose shooter was not seen. */
export interface Sound {
  tile: Tile;
  /** How far its rings have spread, from 0 to 1. Null is the mark that stays. */
  spread: number | null;
  /** It is from the turn before the last one. */
  isOld: boolean;
}

/** A tile that shows what a click would do. */
export interface Pointed {
  tile: Tile;
  /** Whether a move would end there, or the cone of an aim would cover anything. */
  works: boolean;
}

export interface Mark {
  tile: Tile;
  text: string;
  color: string;
}

/** All that one picture of the board shows. */
export interface Scene {
  map: GameMap;
  turn: number;
  doors: SceneDoor[];
  glass: SceneGlass[];
  visible: Tile[];
  /** What was in sight a moment ago, and how far its light has gone, from 0 to 1. */
  fading?: { tiles: Tile[]; part: number };
  squad: Side;
  maxHealth: number;
  cones: SceneCone[];
  pawns: Pawn[];
  bodies: SceneBody[];
  ghosts: (Ghost & { label: string })[];
  /** The ways of enemies, as far as they were seen. Pieces are never joined. */
  trails: { side: Side; pieces: Tile[][] }[];
  /** Of the two layers of a plan, the one that is shown alone. */
  layer: Layer;
  /** Every tile that the player's own plan enters. */
  way: Tile[];
  /** The tiles that a move can end on, while one is chosen. */
  reach: Tile[];
  /** The tiles of the cone that a click would set. */
  offer: Tile[];
  pointed: Pointed[];
  shots: Flight[];
  sounds: Sound[];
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

/** Of what is outside of the map. Darker than any floor. */
export const BACKGROUND = "#060709";
/** The same for whoever looks. The page has those of the squads as CSS variables. */
export const SIDE_COLORS: Record<Side, string> = {
  a: "#4a90e2",
  b: "#e0489a",
  c: "#3fbf7f",
  d: "#f08a24",
  hostile: "#d6dae2",
};
/** Of what is known of enemies, whatever their side: where they are and were, and their shots. */
export const KNOWN_COLOR = "#ff2e3c";

/** In tiles. The height of a type is given in quarters of it. */
export const LEVEL_HEIGHT = 1.4;
export const FIGURE_HEIGHT = 1.15;

/** The tiles of some list, for asking whether one is among them. */
export function tileSet(map: GameMap, tiles: Tile[]): Set<number> {
  return new Set(tiles.map(([x, y]) => y * map.width + x));
}
