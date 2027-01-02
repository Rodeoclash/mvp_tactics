import {
  Box3,
  BoxGeometry,
  type BufferGeometry,
  EdgesGeometry,
  type Group,
  Mesh,
  MeshBasicMaterial,
  Vector3,
} from "three";
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { mergeGeometries } from "three/addons/utils/BufferGeometryUtils.js";
import type { GameMap, TileType } from "./wire";

/** In tiles. Of the wall of a cubicle, and of the rail on top of it. */
const THIN = 0.14;
const RAIL = { wide: 0.22, high: 0.08 };
const PAINT = new MeshBasicMaterial();

/** To the right, down, to the left, and up: a quarter turn each. */
const SIDES = [
  [1, 0],
  [0, 1],
  [-1, 0],
  [0, -1],
] as const;

/** Something that can stand on a tile, as a box of size 1 around the origin would. */
export interface Shape {
  geometry: BufferGeometry;
  /** Of a plain box it depends on what stands beside it. */
  outline: BufferGeometry | null;
}

/** A shape, and how far it is turned around the axis that points up. */
export interface Piece {
  shape: Shape;
  turn: number;
}

export const PLAIN: Piece = {
  shape: { geometry: new BoxGeometry(), outline: null },
  turn: 0,
};

/** Shapes for the types of a map that have a model. */
export class Furniture {
  /** By the name of the model. Null is one that is not there, and is drawn as a box. */
  private readonly models = new Map<string, Shape | null>();
  private readonly partitions = new Map<string, Shape>();
  private readonly rack = shapeOf(rackGeometry());

  constructor(
    /** Something that was drawn as a box has its model now. */
    private readonly onLoaded: () => void,
  ) {}

  /** Fetches the models of a map that were not asked for before. */
  load(map: GameMap): void {
    const names = Object.values(map.types).flatMap(({ model, breaks }) =>
      model === null || breaks || model in this.built ? [] : [model],
    );
    const missing = new Set(names.filter((name) => !this.models.has(name)));
    if (missing.size === 0) return;
    for (const name of missing) this.models.set(name, null);
    const loads = [...missing].map(async (name) => {
      const url = `/models/office/${name}.glb`;
      const loader = new GLTFLoader();
      // The type gives the colour, so the textures of the file are not even unpacked.
      loader.register(() => ({
        name: "plain",
        loadMaterial: async () => PAINT,
      }));
      const { scene } = await loader.loadAsync(url);
      this.models.set(name, shapeOf(fitted(scene)));
    });
    // The boxes stay for those that did not come.
    void Promise.allSettled(loads).then(this.onLoaded);
  }

  pieceOf(map: GameMap, x: number, y: number, type: TileType): Piece {
    const { model } = type;
    if (model === null) return PLAIN;
    const built = this.built[model];
    if (built) return built(map, x, y);
    const shape = this.models.get(model);
    return shape ? { shape, turn: turnOf(map, x, y) } : PLAIN;
  }

  /** Those that no free model fits. */
  private readonly built: Record<
    string,
    (map: GameMap, x: number, y: number) => Piece
  > = {
    partition: (map, x, y) => this.partition(armsOf(map, x, y)),
    server_rack: (map, x, y) => ({ shape: this.rack, turn: turnOf(map, x, y) }),
  };

  /** Each way that it can join is made once, for one of the four ways that it can be turned. */
  private partition(arms: boolean[]): Piece {
    const turned = SIDES.map((_, turns) =>
      SIDES.map((_, side) => (arms[(side + turns) % 4] ? 1 : 0)).join(""),
    );
    const key = [...turned].sort()[0];
    let shape = this.partitions.get(key);
    if (!shape) {
      shape = partitionOf([...key].map((arm) => arm === "1"));
      this.partitions.set(key, shape);
    }
    return { shape, turn: (-turned.indexOf(key) * Math.PI) / 2 };
  }
}

/** The type of what stands on a tile of the lowest level, if anything does. */
export function blockAt(map: GameMap, x: number, y: number): TileType | null {
  const kind = map.palette[map.levels[0][y]?.[x] ?? ""];
  return kind?.object ? map.types[kind.object] : null;
}

/**
 * To which sides something thin goes on from the middle of its tile, in the order of `SIDES`:
 * to others like it, and on to what hides everything behind it, or else straight on.
 */
export function armsOf(map: GameMap, x: number, y: number): boolean[] {
  const own = blockAt(map, x, y);
  const beside = SIDES.map(([dx, dy]) => blockAt(map, x + dx, y + dy));
  const same = beside.map((type) => type !== null && type === own);
  const walls = beside.map((type) => type?.see === false);
  const count = same.filter(Boolean).length;
  if (count > 0) {
    return same.map((joins, side) => {
      const opposite = (side + 2) % 4;
      return joins || (same[opposite] && (count === 1 || walls[side]));
    });
  }
  const isBetween = walls[1] && walls[3];
  const isAcross = walls[0] && walls[2];
  const isDown = !isAcross && (isBetween || walls[1] || walls[3]);
  return [!isDown, isDown, !isDown, isDown];
}

/**
 * Of a model whose front is towards +z: with its back to something, its front to where one can
 * stand, and others like it at its sides.
 */
function turnOf(map: GameMap, x: number, y: number): number {
  const own = blockAt(map, x, y);
  const scores = SIDES.map(([dx, dy]) => {
    const isLike = (right: number, down: number) =>
      blockAt(map, x + right, y + down) === own;
    const front = blockAt(map, x + dx, y + dy);
    const back = blockAt(map, x - dx, y - dy);
    return (
      (front === null ? 2 : 0) +
      (back !== null && back !== own ? 2 : 0) +
      (isLike(dy, dx) ? 1 : 0) +
      (isLike(-dy, -dx) ? 1 : 0)
    );
  });
  const [dx, dy] = SIDES[scores.indexOf(Math.max(...scores))];
  return Math.atan2(dx, dy);
}

/** While it is clear it has the edges of a box, because its own are too many lines. */
function shapeOf(geometry: BufferGeometry): Shape {
  return { geometry, outline: new EdgesGeometry(PLAIN.shape.geometry) };
}

/** All of a model as one geometry with flat sides, stretched to a box of size 1. */
function fitted(scene: Group): BufferGeometry {
  scene.updateMatrixWorld(true);
  const parts: BufferGeometry[] = [];
  scene.traverse((part) => {
    if (!(part instanceof Mesh)) return;
    const own: BufferGeometry = part.geometry;
    const geometry = own.index ? own.toNonIndexed() : own.clone();
    for (const name of Object.keys(geometry.attributes)) {
      if (name !== "position") geometry.deleteAttribute(name);
    }
    parts.push(geometry.applyMatrix4(part.matrixWorld));
  });
  const all = mergeGeometries(parts);
  const box = new Box3().setFromBufferAttribute(
    all.getAttribute("position") as Parameters<
      Box3["setFromBufferAttribute"]
    >[0],
  );
  const middle = box.getCenter(new Vector3());
  const size = box.getSize(new Vector3());
  all.translate(-middle.x, -middle.y, -middle.z);
  all.scale(1 / size.x, 1 / size.y, 1 / size.z);
  all.computeVertexNormals();
  return all;
}

/** A wall from the middle of the tile to each side that it joins, with a rail on top. */
function partitionOf(arms: boolean[]): Shape {
  const top = 0.5 - RAIL.high;
  const parts = [
    ...barsOf(arms, THIN, -0.5, top),
    ...barsOf(arms, RAIL.wide, top, 0.5),
  ];
  // Without the rail, which would only be more lines.
  const outline = mergeGeometries(barsOf(arms, THIN, -0.5, 0.5));
  return {
    geometry: mergeGeometries(parts),
    outline: new EdgesGeometry(outline),
  };
}

/** A box along each axis that has an arm. */
function barsOf(
  [right, down, left, up]: boolean[],
  wide: number,
  bottom: number,
  top: number,
): BufferGeometry[] {
  const bars = [
    { from: left, to: right, isAcross: true },
    { from: up, to: down, isAcross: false },
  ];
  return bars.flatMap(({ from, to, isAcross }) => {
    if (!from && !to) return [];
    const [start, end] = [from ? -0.5 : -wide / 2, to ? 0.5 : wide / 2];
    const bar = new BoxGeometry(end - start, top - bottom, wide);
    bar.translate((start + end) / 2, (bottom + top) / 2, 0);
    return [isAcross ? bar : bar.rotateY(-Math.PI / 2)];
  });
}

/** A cabinet with a row of drawers at its front. */
function rackGeometry(): BufferGeometry {
  const body = new BoxGeometry(0.94, 1, 0.8).translate(0, 0, -0.06);
  const units = Array.from({ length: 6 }, (_, unit) =>
    new BoxGeometry(0.78, 0.1, 0.1).translate(0, -0.38 + unit * 0.15, 0.39),
  );
  return mergeGeometries([body, ...units]);
}
