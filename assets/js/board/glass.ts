import {
  BoxGeometry,
  BufferGeometry,
  Color,
  DoubleSide,
  Float32BufferAttribute,
  Group,
  InstancedMesh,
  type Material,
  Matrix4,
  MeshBasicMaterial,
  MeshLambertMaterial,
  Vector3,
} from "three";
import { armsOf, blockAt } from "./furniture";
import { LEVEL_HEIGHT, type SceneGlass } from "./scene";
import type { GameMap, Glass, Tile } from "./wire";

/** In tiles. Of a pane, and of the frame around it. */
const THICK = 0.04;
const FRAME = 0.07;
/** Of a whole pane. */
const CLEAR = 0.3;
/** Of the frame and of what lies on the floor, next to the colour of the pane. */
const BRIGHTER = 1.25;

const NOTHING = new Matrix4().makeScale(0, 0, 0);
const BOX = new BoxGeometry();
const SPLINTERS = splinters();

/** In tiles, from the middle of a pane: where a box is, and how big. */
type Part = { at: [number, number, number]; size: [number, number, number] };

/** One for each tile with glass. */
interface Pane {
  index: number;
  tile: Tile;
  color: Color;
  sheets: Matrix4[];
  frames: Matrix4[];
  /** Turned along the wall that it was in. */
  turn: number;
}

/** The panes of the lowest level, all in three draws: glass, frames, and what broke. */
export class Panes {
  readonly group = new Group();
  private readonly panes: Pane[];
  private readonly sheets: InstancedMesh;
  private readonly frames: InstancedMesh;
  private readonly broken: InstancedMesh;

  constructor(map: GameMap, glass: Glass[]) {
    this.panes = glass.flatMap(({ tile }) => {
      const type = blockAt(map, ...tile);
      if (!type) return [];
      const tall = (type.height * LEVEL_HEIGHT) / 4;
      return [paneOf(map, tile, tall, new Color(type.colour))];
    });
    const count = (part: "sheets" | "frames") =>
      this.panes.reduce((sum, pane) => sum + pane[part].length, 0);
    this.sheets = this.mesh(
      BOX,
      new MeshBasicMaterial({
        transparent: true,
        opacity: CLEAR,
        depthWrite: false,
      }),
      count("sheets"),
    );
    this.frames = this.mesh(BOX, new MeshLambertMaterial(), count("frames"));
    this.broken = this.mesh(
      SPLINTERS,
      new MeshBasicMaterial({ side: DoubleSide }),
      this.panes.length,
    );
  }

  has(index: number): boolean {
    return this.panes.some((pane) => pane.index === index);
  }

  /** `lightOf` answers from 0 to 1. */
  show(
    glass: SceneGlass[],
    width: number,
    lightOf: (index: number) => number,
  ): void {
    const known = new Map(
      glass.map((pane) => [pane.tile[1] * width + pane.tile[0], pane]),
    );
    let sheet = 0;
    let frame = 0;
    this.panes.forEach(({ index, tile, color, sheets, frames, turn }, at) => {
      const pane = known.get(index);
      const fallen = pane?.broken ? (pane.fallen ?? 1) : 0;
      const light = lightOf(index);
      const lit = color.clone().multiplyScalar(light);
      const bright = color.clone().multiplyScalar(light * BRIGHTER);
      for (const matrix of sheets) {
        this.sheets.setMatrixAt(sheet, fallen > 0 ? NOTHING : matrix);
        this.sheets.setColorAt(sheet++, lit);
      }
      for (const matrix of frames) {
        this.frames.setMatrixAt(frame, fallen > 0 ? NOTHING : matrix);
        this.frames.setColorAt(frame++, bright);
      }
      const mark = new Matrix4()
        .makeRotationY(turn)
        .scale(new Vector3(fallen, 1, fallen))
        .setPosition(tile[0] + 0.5, 0.02, tile[1] + 0.5);
      this.broken.setMatrixAt(at, fallen > 0 ? mark : NOTHING);
      this.broken.setColorAt(at, bright);
    });
    for (const mesh of [this.sheets, this.frames, this.broken]) {
      mesh.instanceMatrix.needsUpdate = true;
      if (mesh.instanceColor) mesh.instanceColor.needsUpdate = true;
    }
  }

  remove(): void {
    this.group.removeFromParent();
    for (const mesh of [this.sheets, this.frames, this.broken]) {
      (mesh.material as Material).dispose();
      mesh.dispose();
    }
  }

  private mesh(
    geometry: BufferGeometry,
    material: Material,
    count: number,
  ): InstancedMesh {
    const mesh = new InstancedMesh(geometry, material, count);
    // Its bounds are those of a single one.
    mesh.frustumCulled = false;
    mesh.visible = count > 0;
    this.group.add(mesh);
    return mesh;
  }
}

function paneOf(map: GameMap, tile: Tile, tall: number, color: Color): Pane {
  const [right, down, left, up] = armsOf(map, ...tile);
  const parts = (boxes: (start: number, end: number) => Part[]) =>
    [
      { from: left, to: right, turn: 0 },
      { from: up, to: down, turn: -Math.PI / 2 },
    ].flatMap(({ from, to, turn }) => {
      if (!from && !to) return [];
      const ends = [from ? -0.5 : 0, to ? 0.5 : 0] as const;
      return boxes(...ends).map((box) => placed(box, turn, tile));
    });
  return {
    index: tile[1] * map.width + tile[0],
    tile,
    color,
    sheets: parts((start, end) => [
      {
        at: [(start + end) / 2, tall / 2, 0],
        size: [end - start, tall, THICK],
      },
    ]),
    frames: parts((start, end) => [
      ...[FRAME / 2, tall - FRAME / 2].map(
        (height): Part => ({
          at: [(start + end) / 2, height, 0],
          size: [end - start, FRAME, FRAME],
        }),
      ),
      ...[start + FRAME / 4, end - FRAME / 4].map(
        (along): Part => ({
          at: [along, tall / 2, 0],
          size: [FRAME / 2, tall, FRAME],
        }),
      ),
    ]),
    turn: right || left ? 0 : Math.PI / 2,
  };
}

/** A part of a pane that goes from left to right, turned and brought to its tile. */
function placed({ at, size }: Part, turn: number, [x, y]: Tile): Matrix4 {
  return new Matrix4()
    .makeTranslation(x + 0.5, 0, y + 0.5)
    .multiply(new Matrix4().makeRotationY(turn))
    .multiply(new Matrix4().makeTranslation(...at))
    .multiply(new Matrix4().makeScale(...size));
}

/** What is left of a pane, flat on the floor along where it stood. */
function splinters(): BufferGeometry {
  const points = [
    [-0.42, -0.06, 0.1],
    [-0.27, 0.13, 0.08],
    [-0.16, -0.12, 0.13],
    [-0.03, 0.08, 0.11],
    [0.1, -0.15, 0.08],
    [0.17, 0.1, 0.13],
    [0.31, -0.07, 0.11],
    [0.42, 0.11, 0.07],
  ].flatMap(([x, y, size], splinter) =>
    [0, 2.3, 3.9].flatMap((corner) => {
      const angle = corner + splinter * 1.7;
      return [x + size * Math.cos(angle), 0, y + size * Math.sin(angle)];
    }),
  );
  const geometry = new BufferGeometry();
  geometry.setAttribute("position", new Float32BufferAttribute(points, 3));
  return geometry;
}
