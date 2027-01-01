import {
  AmbientLight,
  BoxGeometry,
  Color,
  DirectionalLight,
  InstancedMesh,
  Matrix4,
  MeshLambertMaterial,
  Vector3,
  WebGLRenderer,
  Scene as World,
} from "three";
import type { Eye } from "./eye";
import { Figures } from "./figures";
import { BACKGROUND, LEVEL_HEIGHT, type Scene, tileSet } from "./scene";
import type { GameMap, Tile } from "./wire";

/** How much of its colour something keeps that nobody of the squad sees. */
const DIM = 0.3;
/** Of a floor. What is left of the tile is the grid. */
const FLOOR_WIDTH = 0.96;
const FLOOR_DEPTH = 0.1;
/** Of a block that would hide somebody, and of an open door. */
const CUT_HEIGHT = 0.15;
const OPEN_HEIGHT = 0.04;

interface Box {
  x: number;
  y: number;
  /** Index of the tile in its level. */
  index: number;
  level: number;
  /** Where its bottom is, and how high it is. */
  base: number;
  height: number;
  color: Color;
}

/**
 * The board and the characters in 3D.
 *
 * Of what would hide a character, a ghost, a body, or the tile under the mouse from the
 * camera, blocks are cut down to a low rim, and floors of higher levels are left out.
 */
export class Stage {
  private readonly renderer: WebGLRenderer;
  private readonly world = new World();
  private readonly light = new DirectionalLight("#ffffff", 0.56 * Math.PI);
  private readonly figures: Figures;
  private layout: Layout | null = null;

  constructor(canvas: HTMLCanvasElement, onLoaded: () => void) {
    this.renderer = new WebGLRenderer({ canvas, antialias: true });
    this.world.background = new Color(BACKGROUND);
    this.figures = new Figures(onLoaded);
    this.world.add(
      new AmbientLight("#ffffff", 0.5 * Math.PI),
      this.light,
      this.figures.group,
    );
  }

  resize(width: number, height: number): void {
    this.renderer.setPixelRatio(window.devicePixelRatio);
    this.renderer.setSize(width, height);
  }

  draw(scene: Scene, eye: Eye): void {
    if (this.layout?.map !== scene.map) {
      this.layout?.remove();
      this.layout = new Layout(scene.map);
      this.world.add(this.layout.floors, this.layout.blocks);
    }
    this.layout.show(scene, eye.towards);
    this.figures.show(scene);

    // Turns with the view, so that the two sides of a block that are seen always differ.
    const { x, y, z } = eye.towards;
    this.light.position.set(x - 0.9 * z, 2.4 * y, z + 0.9 * x);
    this.renderer.render(this.world, eye.camera);
  }

  destroy(): void {
    this.renderer.dispose();
    this.renderer.forceContextLoss();
  }
}

/** Floors and blocks, one box for each. */
class Layout {
  readonly floors: InstancedMesh;
  readonly blocks: InstancedMesh;
  private readonly floorBoxes: Box[] = [];
  private readonly blockBoxes: Box[] = [];

  constructor(readonly map: GameMap) {
    map.levels.forEach((rows, level) => {
      rows.forEach((row, y) => {
        [...row].forEach((char, x) => {
          this.addTile(char, x, y, level);
        });
      });
    });
    this.floors = boxes(this.floorBoxes.length);
    this.blocks = boxes(this.blockBoxes.length);
  }

  remove(): void {
    for (const mesh of [this.floors, this.blocks]) {
      mesh.removeFromParent();
      mesh.dispose();
    }
  }

  show(scene: Scene, towards: Vector3): void {
    const { map } = this;
    const lit = tileSet(map, scene.visible);
    const open = tileSet(
      map,
      scene.doors.filter((door) => door.open).map(({ tile }) => tile),
    );
    const tints = new Map<number, { color: Color; alpha: number }[]>();
    for (const { tiles, color, alpha } of scene.tints) {
      const tint = { color: new Color(color), alpha };
      for (const index of tileSet(map, tiles)) {
        const others = tints.get(index);
        if (others) others.push(tint);
        else tints.set(index, [tint]);
      }
    }
    const hiding = this.hiding(targetsOf(scene), towards);

    const matrix = new Matrix4();
    const color = new Color();
    const put = (
      mesh: InstancedMesh,
      at: number,
      box: Box,
      size: { width: number; height: number },
      tinted: boolean,
    ) => {
      const { x, y, base, index } = box;
      matrix.makeScale(size.width, size.height, size.width);
      matrix.setPosition(x + 0.5, base + size.height / 2, y + 0.5);
      mesh.setMatrixAt(at, matrix);

      color.copy(box.color);
      if (!lit.has(index)) color.multiplyScalar(DIM);
      if (tinted) {
        for (const tint of tints.get(index) ?? []) {
          color.lerp(tint.color, tint.alpha);
        }
      }
      mesh.setColorAt(at, color);
    };

    // What the squad is told of tiles is about the lowest level, until maps have a second.
    this.floorBoxes.forEach((box, at) => {
      const gone = box.level > 0 && hiding[box.level].has(box.index);
      const size = { width: gone ? 0 : FLOOR_WIDTH, height: box.height };
      put(this.floors, at, box, size, box.level === 0);
    });
    this.blockBoxes.forEach((box, at) => {
      const flat = box.level === 0 && open.has(box.index);
      const cut = hiding[box.level].has(box.index);
      const most = flat ? OPEN_HEIGHT : cut ? CUT_HEIGHT : box.height;
      const size = { width: 1, height: Math.min(most, box.height) };
      put(this.blocks, at, box, size, flat);
    });
    for (const mesh of [this.floors, this.blocks]) {
      mesh.instanceMatrix.needsUpdate = true;
      if (mesh.instanceColor) mesh.instanceColor.needsUpdate = true;
    }
  }

  private addTile(char: string, x: number, y: number, level: number): void {
    const { palette, types, width } = this.map;
    // What the palette does not name is a gap.
    const kind = palette[char];
    if (!kind) return;

    const place = { x, y, index: y * width + x, level };
    const ground = level * LEVEL_HEIGHT;
    this.floorBoxes.push({
      ...place,
      base: ground - FLOOR_DEPTH,
      height: FLOOR_DEPTH,
      color: new Color(types[kind.terrain].colour),
    });

    let base = ground;
    for (const id of [kind.terrain, kind.object]) {
      if (id === null || types[id].height === 0) continue;
      const height = (types[id].height * LEVEL_HEIGHT) / 4;
      const color = new Color(types[id].colour);
      this.blockBoxes.push({ ...place, base, height, color });
      base += height;
    }
  }

  /** By level, the tiles that lie between any part of the targets and the camera. */
  private hiding(targets: Tile[], towards: Vector3): Set<number>[] {
    const { map } = this;
    const hiding = map.levels.map(() => new Set<number>());
    const top = map.levels.length * LEVEL_HEIGHT;
    for (const [x, y] of targets) {
      for (const [dx, dy] of CORNERS) {
        const at = new Vector3(x + dx, 0.01, y + dy);
        for (; at.y < top; at.addScaledVector(towards, 0.15)) {
          const column = Math.floor(at.x);
          const row = Math.floor(at.z);
          if (column < 0 || row < 0) break;
          if (column >= map.width || row >= map.height) break;
          const level = Math.floor(at.y / LEVEL_HEIGHT);
          hiding[level].add(row * map.width + column);
        }
      }
    }
    return hiding;
  }
}

/** Just inside of a tile. */
const CORNERS = [
  [0.05, 0.05],
  [0.95, 0.05],
  [0.05, 0.95],
  [0.95, 0.95],
];

function targetsOf(scene: Scene): Tile[] {
  return [
    ...scene.pawns.map(({ at }) => at),
    ...scene.ghosts.map(({ tile }) => tile),
    ...scene.bodies.map(({ tile }) => tile),
    ...scene.stands.map(({ tile }) => tile),
    ...(scene.hover ? [scene.hover] : []),
  ];
}

const BOX = new BoxGeometry();
const BOX_MATERIAL = new MeshLambertMaterial();

function boxes(count: number): InstancedMesh {
  const mesh = new InstancedMesh(BOX, BOX_MATERIAL, count);
  // Its bounds are those of a single box.
  mesh.frustumCulled = false;
  return mesh;
}
