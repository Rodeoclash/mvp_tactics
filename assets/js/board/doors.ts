import {
  BoxGeometry,
  Color,
  Group,
  Mesh,
  MeshBasicMaterial,
  MeshLambertMaterial,
} from "three";
import { LEVEL_HEIGHT, type SceneDoor } from "./scene";
import type { Door, GameMap, TileType } from "./wire";

/** In tiles. The leaf hangs at one face of the wall, so that it opens inside its tile. */
const POST = 0.09;
const FACE = -0.3;
const DEPTH = 0.26;
const THICK = 0.08;
const WIDE_OPEN = (88 * Math.PI) / 180;
/** Of a door that would hide somebody. */
const CLEAR = 0.3;

const BOX = new BoxGeometry();
const FRAME = new Color("#39414f");
const HANDLE = new Color("#ffe9b0");

/** The doors of the lowest level: a frame in the wall, and a leaf that swings. */
export class Doors {
  readonly group = new Group();
  private readonly doors = new Map<number, Leaf>();

  constructor(map: GameMap, doors: Door[]) {
    for (const { tile } of doors) {
      const [x, y] = tile;
      const index = y * map.width + x;
      const type = blockAt(map, x, y);
      if (!type) continue;
      const leaf = new Leaf(map, x, y, type);
      this.doors.set(index, leaf);
      this.group.add(leaf.group);
    }
  }

  has(index: number): boolean {
    return this.doors.has(index);
  }

  /** `lightOf` is from 0 to 1, and `cutOf` says how much a door has to let through. */
  show(
    doors: SceneDoor[],
    width: number,
    lightOf: (index: number) => number,
    cutOf: (index: number) => number,
  ): void {
    for (const { tile, open, swing } of doors) {
      const index = tile[1] * width + tile[0];
      const turned = open ? (swing ?? 1) : 0;
      this.doors.get(index)?.show(turned, lightOf(index), cutOf(index));
    }
  }

  remove(): void {
    this.group.removeFromParent();
    for (const leaf of this.doors.values()) leaf.dispose();
  }
}

class Leaf {
  readonly group = new Group();
  private readonly hinge = new Group();
  private readonly frame = new MeshLambertMaterial();
  private readonly leaf = new MeshLambertMaterial();
  private readonly handle = new MeshBasicMaterial();
  private readonly color: Color;
  /** Which way it opens, as the post it hangs on can be either. */
  private readonly way: number;

  constructor(
    map: GameMap,
    x: number,
    y: number,
    { height, colour }: TileType,
  ) {
    this.color = new Color(colour);
    const tall = (height * LEVEL_HEIGHT) / 4;
    this.group.position.set(x + 0.5, 0, y + 0.5);
    // Along the wall it sits in, which is where something stands on both sides.
    const across = blocks(map, x - 1, y) && blocks(map, x + 1, y);
    this.group.rotation.y = across ? 0 : Math.PI / 2;

    const post = 0.5 - POST / 2;
    this.add(
      this.group,
      this.frame,
      [POST, tall, DEPTH],
      [-post, tall / 2, FACE],
    );
    this.add(
      this.group,
      this.frame,
      [POST, tall, DEPTH],
      [post, tall / 2, FACE],
    );
    this.add(
      this.group,
      this.frame,
      [1, POST, DEPTH],
      [0, tall - POST / 2, FACE],
    );

    // Of two doors side by side, each hangs on the wall and not on the other one. After
    // the turn of a door along y, its own x goes against y.
    const [nextX, nextY] = across ? [x - 1, y] : [x, y + 1];
    this.way = blockAt(map, nextX, nextY)?.walk ? 1 : -1;
    const width = 1 - 2 * POST - 0.02;
    const high = tall - POST - 0.03;
    this.hinge.position.set(this.way * (width / 2), 0, FACE);
    this.group.add(this.hinge);
    const middle = (-this.way * width) / 2;
    this.add(
      this.hinge,
      this.leaf,
      [width, high, THICK],
      [middle, high / 2, 0],
    );
    const grip = -this.way * (width - 0.12);
    this.add(
      this.hinge,
      this.handle,
      [0.05, 0.2, THICK + 0.06],
      [grip, 0.5 * high, 0],
    );
  }

  show(turned: number, light: number, cut: number): void {
    this.hinge.rotation.y = this.way * turned * WIDE_OPEN;
    this.frame.color.copy(FRAME).multiplyScalar(light);
    this.leaf.color.copy(this.color).multiplyScalar(light);
    this.handle.color.copy(HANDLE).multiplyScalar(light);
    for (const material of [this.frame, this.leaf, this.handle]) {
      const clear = cut > 0;
      if (material.transparent !== clear) material.needsUpdate = true;
      material.transparent = clear;
      material.opacity = 1 - (1 - CLEAR) * cut;
    }
  }

  dispose(): void {
    for (const material of [this.frame, this.leaf, this.handle]) {
      material.dispose();
    }
  }

  private add(
    to: Group,
    material: MeshLambertMaterial | MeshBasicMaterial,
    size: [number, number, number],
    at: [number, number, number],
  ): void {
    const box = new Mesh(BOX, material);
    box.scale.set(...size);
    box.position.set(...at);
    to.add(box);
  }
}

/** The type of what stands on a tile of the lowest level, if anything does. */
function blockAt(map: GameMap, x: number, y: number): TileType | null {
  const kind = map.palette[map.levels[0][y]?.[x] ?? ""];
  return kind?.object ? map.types[kind.object] : null;
}

/** A wall, or another door. */
function blocks(map: GameMap, x: number, y: number): boolean {
  return blockAt(map, x, y)?.see === false;
}
