import {
  KNOWN_COLOR,
  type Layer,
  type Pawn,
  type Scene,
  type SceneCone,
} from "./scene";
import type { Tile } from "./wire";

// What lies on the floor: blue is movement, yellow is firing, and red is what is known of
// enemies.

/** Away from the blue of the squad, and from the amber of doors and the bronze of cover. */
const MOVING = "#1f6bff";
const FIRING = "#fff000";
/** Under the mouse, where a click does not do what it is for. */
const DULL = "#a3a6ad";

/** How much of its colour a fill puts on the floor. */
const REACH = 0.22;
/** The same out of sight, where the floor is dark and a colour stands out more. */
const REACH_UNSEEN = 0.13;
const WAY = 0.68;
const WAY_END = 0.9;
/** Of a cone that is armed, and of one that is not, which a click would set or a plan is late for. */
const CONE_ARMED = 0.76;
const CONE_HALF = CONE_ARMED / 2;
const CONE_FIRES = 0.95;
const TRAIL = 0.3;
const ENEMY = 0.6;
const POINTED = 0.86;
const POINTED_DULL = 0.45;
/** In tiles. How long the wedge is that stands for the cone of somebody else in the squad. */
const WEDGE = 2.5;

export interface Fill {
  tile: Tile;
  color: string;
  alpha: number;
}

/** One for each tile that has any. What comes later lies over what comes before. */
export function fillsOf(scene: Scene): Fill[] {
  const { cones, layer, pointed, way } = scene;
  const cover = new Cover();

  // Where something lies over a trail, its arrows are left.
  cover.fill(trodden(scene), KNOWN_COLOR, TRAIL);
  const seen = new Set(scene.visible.map(keyOf));
  for (const tile of scene.reach) {
    const alpha = seen.has(keyOf(tile)) ? REACH : REACH_UNSEEN;
    cover.fill([tile], MOVING, alpha);
  }
  if (layer !== "move") {
    // A wedge in the player's own cone would make a part of it look armed that is not.
    const [own, mates] = [true, false].map((yours) =>
      cones.filter((cone) => cone.yours === yours),
    );
    for (const cone of [...mates, ...own]) fillCone(cover, cone);
    cover.fillAround(scene.offer, FIRING, CONE_HALF);
  }
  if (layer !== "aim") cover.fill(way.slice(0, -1), MOVING, WAY);
  cover.fill(way.slice(-1), MOVING, WAY_END);
  if (scene.spot) cover.fill([scene.spot], MOVING, POINTED);
  for (const { tile, works } of pointed) {
    if (works) cover.fill([tile], POINTING[layer ?? "move"], POINTED);
    else cover.fill([tile], DULL, POINTED_DULL);
  }

  const working = new Set(
    pointed.filter(({ works }) => works).map(({ tile }) => keyOf(tile)),
  );
  for (const { tile, alpha } of enemiesOf(scene)) {
    const strength = working.has(keyOf(tile)) ? POINTED : ENEMY;
    cover.fill([tile], KNOWN_COLOR, alpha * strength);
  }
  return cover.fills();
}

const POINTING: Record<NonNullable<Layer>, string> = {
  move: MOVING,
  aim: FIRING,
};

/**
 * What is filled in. Two colours on one tile would make a third that means nothing, so the later
 * one takes the place of the other.
 */
class Cover {
  private readonly tiles = new Map<string, Fill>();

  fill(tiles: Tile[], color: string, alpha: number): void {
    for (const tile of tiles) {
      this.tiles.set(keyOf(tile), { tile, color, alpha });
    }
  }

  /** Leaves out the tiles that have the colour already. */
  fillAround(tiles: Tile[], color: string, alpha: number): void {
    const free = tiles.filter(
      (tile) => this.tiles.get(keyOf(tile))?.color !== color,
    );
    this.fill(free, color, alpha);
  }

  fills(): Fill[] {
    return [...this.tiles.values()];
  }
}

function keyOf(tile: Tile): string {
  return tile.join();
}

/** Where the middle of somebody on the way from one tile to the next is. */
function nearest([x, y]: Tile): Tile {
  return [Math.round(x), Math.round(y)];
}

/** Of the others only the beginning. */
function fillCone(cover: Cover, cone: SceneCone): void {
  const { from, tiles, armed, alpha, flash, yours } = cone;
  const steady = CONE_HALF + (CONE_ARMED - CONE_HALF) * armed;
  const strength = alpha * (steady + (CONE_FIRES - steady) * flash);
  const shown = yours
    ? tiles
    : tiles.filter(([x, y]) => Math.hypot(x - from[0], y - from[1]) <= WEDGE);
  cover.fill(shown, FIRING, strength);
}

/** Each tile where an enemy was seen to walk, once. */
function trodden({ trails }: Scene): Tile[] {
  const tiles = trails.flatMap(({ pieces }) => pieces.flat().map(nearest));
  return [...new Map(tiles.map((tile) => [keyOf(tile), tile])).values()];
}

/** Those in sight, and where the others were seen last. */
function enemiesOf({
  pawns,
  ghosts,
  squad,
}: Scene): { tile: Tile; alpha: number }[] {
  const isEnemy = ({ side }: Pawn) => side !== squad;
  return [
    ...ghosts.map(({ tile }) => ({ tile, alpha: 1 })),
    ...pawns.filter(isEnemy).map(({ at, motion }) => ({
      tile: nearest(at),
      alpha: motion?.alpha ?? 1,
    })),
  ];
}
