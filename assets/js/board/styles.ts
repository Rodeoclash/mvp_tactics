import { TEAM_STRENGTH } from "./plans";
import type { Scene, SceneCone } from "./scene";
import type { Tile } from "./wire";

// Temporary, to compare pictures: `?style=` in the address, or `window.__board.setStyle(name)`.
// What sets the styles apart is all in this file. The rest of the board only draws a `Look`
// where a scene has one. Once one is chosen, the others go, and the switch with them.

export const STYLE_NAMES = ["now", "a", "b", "c"] as const;
export type StyleName = (typeof STYLE_NAMES)[number];

interface Style {
  /** Whether the others of the squad have their way and their whole cone. */
  matesInFull: boolean;
  /** Only what belongs to the chosen button is drawn, and the floor says what is in sight. */
  oneLayer: boolean;
}

const STYLES: Record<Exclude<StyleName, "now">, Style> = {
  a: { matesInFull: true, oneLayer: false },
  b: { matesInFull: false, oneLayer: false },
  c: { matesInFull: false, oneLayer: true },
};

/** Away from the blue of the squad, and from the amber of doors and the bronze of cover. */
const MOVING = "#1f6bff";
const FIRING = "#fff000";
const KNOWN = "#ff2e3c";

/** How much of its colour a fill puts on the floor. */
const REACH = 0.22;
/** The same out of sight, where the floor is dark and a colour stands out more. */
const REACH_UNSEEN = 0.13;
const WAY = 0.5;
const WAY_END = 0.85;
const CONE_PALE = 0.2;
const CONE_ARMED = 0.42;
const CONE_FIRES = 0.8;
const TRAIL = 0.3;
const GHOST = 0.6;
const POINTED = 0.75;
/** Of the others in the squad, next to that of the player. */
const MATE = 1 / 3;
/** In tiles. How long the wedge is that stands for a cone. */
const WEDGE = 2.5;
/** What a floor keeps of its colour out of sight, where that is to be seen at a glance. */
const DARK = 0.12;

/** What the next click is. Null if there is none to plan. */
export type Layer = "move" | "aim" | null;

export interface Fill {
  tile: Tile;
  color: string;
  alpha: number;
}

/** How a scene is drawn without lines. */
export interface Look {
  /** On the floor, one for each tile. */
  fills: Fill[];
  /** Of all that is known of enemies who are not in sight. */
  known: string;
  /** Whether it is marked where the others of the squad stand now, if their plans move them. */
  matePlaces: boolean;
  /** What a floor out of sight keeps of its colour. Null is as much as anything else. */
  dark: number | null;
  /** Whether there are gaps between floors only where something is filled in. */
  gapsInFills: boolean;
}

export function styleOf(name: string | null): StyleName {
  return STYLE_NAMES.find((style) => style === name) ?? "now";
}

/**
 * `reach` is there only while a move is chosen, and `refused` is whether a click on the tile
 * under the mouse would do nothing.
 */
export function dress(
  scene: Scene,
  name: StyleName,
  { layer, reach, refused }: { layer: Layer; reach: Tile[]; refused: boolean },
): Scene {
  if (name === "now") return scene;
  const { matesInFull, oneLayer } = STYLES[name];
  const only = oneLayer ? layer : null;
  const cones = scene.cones.filter(({ offered }) => !offered);
  const own = cones.filter(({ yours }) => yours);
  const mates = cones.filter(({ yours }) => !yours);
  const ways = scene.ways.filter(({ kind }) => kind !== "offered");
  const ghosts = scene.ghosts.map(({ tile }) => tile);
  const cover = new Cover();

  // What comes later lies over what comes before. Of the trails the arrows are left then.
  if (matesInFull) {
    for (const cone of mates) {
      cover.fill(cone.tiles, FIRING, MATE * strengthOf(cone));
    }
    for (const { kind, tiles } of ways) {
      if (kind === "team") fillWay(cover, tiles, MATE);
    }
  }
  cover.fill(trodden(scene), KNOWN, TRAIL);
  const seen = new Set(scene.visible.map((tile) => tile.join()));
  for (const tile of reach) {
    const alpha = seen.has(tile.join()) ? REACH : REACH_UNSEEN;
    cover.fill([tile], MOVING, alpha);
  }
  if (only !== "move") {
    if (!matesInFull) {
      for (const cone of mates) {
        cover.fill(wedgeOf(cone), FIRING, MATE * strengthOf(cone));
      }
    }
    for (const cone of own) cover.fill(cone.tiles, FIRING, strengthOf(cone));
  }
  for (const { kind, tiles } of ways) {
    if (kind === "own") fillWay(cover, tiles.slice(only === "aim" ? -2 : 0), 1);
  }
  cover.fill(ghosts, KNOWN, GHOST);
  if (scene.spot) cover.fill([scene.spot], MOVING, POINTED);
  if (scene.hover && layer && !refused) {
    cover.fill([scene.hover], layer === "move" ? MOVING : FIRING, POINTED);
  }

  const look = {
    fills: cover.fills(),
    known: KNOWN,
    matePlaces: matesInFull,
    dark: oneLayer ? DARK : null,
    gapsInFills: oneLayer,
  };
  return { ...scene, look };
}

/**
 * What is filled in. Two colours on one tile would make a third that means nothing, so the later
 * one takes the place of the other. More of the same colour makes it stronger.
 */
class Cover {
  private readonly tiles = new Map<string, Fill>();

  fill(tiles: Tile[], color: string, alpha: number): void {
    for (const tile of tiles) {
      const under = this.tiles.get(tile.join());
      const left = under?.color === color ? 1 - under.alpha : 1;
      const fill = { tile, color, alpha: 1 - left * (1 - alpha) };
      this.tiles.set(tile.join(), fill);
    }
  }

  fills(): Fill[] {
    return [...this.tiles.values()];
  }
}

/** The tiles entered. Where somebody stands now is marked already. */
function fillWay(cover: Cover, tiles: Tile[], part: number): void {
  cover.fill(tiles.slice(1, -1), MOVING, WAY * part);
  cover.fill(tiles.slice(1).slice(-1), MOVING, WAY_END * part);
}

/** In a plan, as the turn will end, and not as far as the ghost has walked it. */
function strengthOf({ armed, armsInTurn, alpha, flash, yours }: SceneCone) {
  const ready = armsInTurn === undefined ? armed : Number(armsInTurn);
  const steady = CONE_PALE + (CONE_ARMED - CONE_PALE) * ready;
  // That of the others is weaker already, as an outline.
  const there = yours ? alpha : alpha / TEAM_STRENGTH;
  return there * (steady + (CONE_FIRES - steady) * flash);
}

/** The tiles of a cone that are next to whoever aims it. */
function wedgeOf({ from, tiles }: SceneCone): Tile[] {
  return tiles.filter(
    ([x, y]) => Math.hypot(x - from[0], y - from[1]) <= WEDGE,
  );
}

/** Each tile where an enemy was seen to walk, once. */
function trodden({ trails }: Scene): Tile[] {
  const tiles = new Map<string, Tile>();
  for (const [x, y] of trails.flatMap(({ pieces }) => pieces.flat())) {
    // While a turn plays, a trail ends between two tiles.
    const tile: Tile = [Math.round(x), Math.round(y)];
    tiles.set(tile.join(), tile);
  }
  return [...tiles.values()];
}
