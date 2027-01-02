import {
  BoxGeometry,
  type BufferGeometry,
  Color,
  EdgesGeometry,
  Group,
  LineBasicMaterial,
  LineSegments,
  Mesh,
  MeshBasicMaterial,
  MeshLambertMaterial,
} from "three";
import { mergeGeometries } from "three/addons/utils/BufferGeometryUtils.js";
import { blockAt } from "./furniture";
import { lineColor, opacityOf } from "./panes";
import { LEVEL_HEIGHT, type SceneDoor } from "./scene";
import type { Door, GameMap, TileType } from "./wire";

/** In tiles. The leaf hangs at one face of the wall, so that it opens inside its tile. */
const POST = 0.09;
const FACE = -0.3;
const DEPTH = 0.26;
const THICK = 0.08;
const WIDE_OPEN = (88 * Math.PI) / 180;

const BOX = new BoxGeometry();
const EDGES = new EdgesGeometry(BOX);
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

  /** Both answer from 0 to 1: how much light is on a door, and how clear it is. */
  show(
    doors: SceneDoor[],
    width: number,
    lightOf: (index: number) => number,
    clearOf: (index: number) => number,
    hasLines: boolean,
  ): void {
    for (const { tile, open, swing } of doors) {
      const index = tile[1] * width + tile[0];
      const turned = open ? (swing ?? 1) : 0;
      this.doors
        .get(index)
        ?.show(turned, lightOf(index), clearOf(index), hasLines);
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
  private readonly posts: BufferGeometry;
  private readonly frame = new MeshLambertMaterial();
  private readonly leaf = new MeshLambertMaterial();
  private readonly handle = new MeshBasicMaterial();
  /** Of the outline, which is there while the door is clear. */
  private readonly line = new LineBasicMaterial({ transparent: true });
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

    this.posts = frameOf(tall);
    this.group.add(new Mesh(this.posts, this.frame));

    // Of two doors side by side, each hangs on the wall and not on the other one. After
    // the turn of a door along y, its own x goes against y.
    const [nextX, nextY] = across ? [x - 1, y] : [x, y + 1];
    this.way = blockAt(map, nextX, nextY)?.walk ? 1 : -1;
    const width = 1 - 2 * POST - 0.02;
    const high = tall - POST - 0.03;
    this.hinge.position.set(this.way * (width / 2), 0, FACE);
    this.group.add(this.hinge);
    const middle = (-this.way * width) / 2;
    this.add(this.leaf, [width, high, THICK], [middle, high / 2, 0]);
    const grip = -this.way * (width - 0.12);
    this.add(this.handle, [0.05, 0.2, THICK + 0.06], [grip, 0.5 * high, 0]);
  }

  show(turned: number, light: number, clear: number, hasLines: boolean): void {
    this.hinge.rotation.y = this.way * turned * WIDE_OPEN;
    this.frame.color.copy(FRAME).multiplyScalar(light);
    this.leaf.color.copy(this.color).multiplyScalar(light);
    this.handle.color.copy(HANDLE).multiplyScalar(light);
    for (const material of [this.frame, this.leaf, this.handle]) {
      const isClear = clear > 0;
      if (material.transparent !== isClear) material.needsUpdate = true;
      material.transparent = isClear;
      material.depthWrite = !isClear;
      material.opacity = opacityOf(clear);
    }
    this.line.visible = hasLines && clear > 0;
    this.line.color.copy(lineColor(this.leaf.color));
    this.line.opacity = clear;
  }

  dispose(): void {
    this.posts.dispose();
    for (const material of [this.frame, this.leaf, this.handle, this.line]) {
      material.dispose();
    }
  }

  /** To what swings. */
  private add(
    material: MeshLambertMaterial | MeshBasicMaterial,
    size: [number, number, number],
    at: [number, number, number],
  ): void {
    const box = new Mesh(BOX, material);
    box.scale.set(...size);
    box.position.set(...at);
    // Those of the frame would be lost in those of the walls beside it.
    if (material === this.leaf) box.add(new LineSegments(EDGES, this.line));
    this.hinge.add(box);
  }
}

/** Two posts and what lies on them. */
function frameOf(tall: number): BufferGeometry {
  const post = 0.5 - POST / 2;
  return mergeGeometries([
    new BoxGeometry(POST, tall, DEPTH).translate(-post, tall / 2, FACE),
    new BoxGeometry(POST, tall, DEPTH).translate(post, tall / 2, FACE),
    new BoxGeometry(1, POST, DEPTH).translate(0, tall - POST / 2, FACE),
  ]);
}

/** A wall, or another door. */
function blocks(map: GameMap, x: number, y: number): boolean {
  return blockAt(map, x, y)?.see === false;
}
