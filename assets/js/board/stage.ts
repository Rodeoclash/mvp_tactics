import {
  AmbientLight,
  BoxGeometry,
  Color,
  DirectionalLight,
  InstancedMesh,
  Matrix4,
  MeshLambertMaterial,
  type Object3D,
  Vector3,
  WebGLRenderer,
  Scene as World,
} from "three";
import { Doors } from "./doors";
import { Effects } from "./effects";
import type { Eye } from "./eye";
import { Figures } from "./figures";
import { BACKGROUND, LEVEL_HEIGHT, type Scene, tileSet } from "./scene";
import { clamp } from "./tracks";
import type { Door, GameMap, Tile } from "./wire";

/** How much of its colour something keeps that nobody of the squad sees. */
const DIM = 0.3;
/** Of a floor. What is left of the tile is the grid. */
const FLOOR_WIDTH = 0.96;
const FLOOR_DEPTH = 0.1;
/** Of a block that would hide somebody, and the milliseconds in which it gets there. */
const CUT_HEIGHT = 0.15;
const CUTTING = 180;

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
 * camera, blocks are cut down to a low rim, doors let it through, and floors of higher
 * levels are left out.
 */
export class Stage {
  private readonly renderer: WebGLRenderer;
  private readonly world = new World();
  private readonly light = new DirectionalLight("#ffffff", 0.56 * Math.PI);
  private readonly figures: Figures;
  private readonly effects = new Effects();
  private layout: Layout | null = null;
  private drawnAt: number | null = null;

  constructor(
    canvas: HTMLCanvasElement,
    /** Asks for another picture: when the models are there, and while something moves. */
    private readonly again: () => void,
  ) {
    this.renderer = new WebGLRenderer({ canvas, antialias: true });
    this.world.background = new Color(BACKGROUND);
    this.figures = new Figures(again);
    this.world.add(
      new AmbientLight("#ffffff", 0.5 * Math.PI),
      this.light,
      this.figures.group,
      this.effects.group,
    );
  }

  resize(width: number, height: number): void {
    this.renderer.setPixelRatio(window.devicePixelRatio);
    this.renderer.setSize(width, height);
  }

  draw(scene: Scene, eye: Eye): void {
    if (!this.layout?.isOf(scene.map)) {
      this.layout?.remove();
      this.layout = new Layout(scene.map, scene.doors);
      this.world.add(...this.layout.parts());
    }
    const now = performance.now();
    const elapsed = this.drawnAt === null ? 0 : now - this.drawnAt;
    const cutting = this.layout.show(scene, eye.towards, elapsed);
    this.figures.show(scene);
    this.effects.show(scene, eye.camera, (id) => this.figures.muzzleOf(id));

    // Turns with the view, so that the two sides of a block that are seen always differ.
    const { x, y, z } = eye.towards;
    this.light.position.set(x - 0.9 * z, 2.4 * y, z + 0.9 * x);
    this.renderer.render(this.world, eye.camera);

    const moving = cutting || scene.playing === true;
    this.drawnAt = moving ? now : null;
    if (moving) this.again();
  }

  destroy(): void {
    this.renderer.dispose();
    this.renderer.forceContextLoss();
  }
}

/** Floors and blocks, one box for each, and doors. */
class Layout {
  readonly floors: InstancedMesh;
  readonly blocks: InstancedMesh;
  private readonly floorBoxes: Box[] = [];
  private readonly blockBoxes: Box[] = [];
  private readonly doors: Doors;
  /** By level and tile, how far the cut of what stands there is, from 0 to 1. */
  private readonly cuts: Float32Array;
  private isNew = true;

  constructor(
    private map: GameMap,
    doors: Door[],
  ) {
    this.doors = new Doors(map, doors);
    this.cuts = new Float32Array(map.levels.length * map.width * map.height);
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

  /** The same map comes anew with each planning phase, and is compared once. */
  isOf(map: GameMap): boolean {
    if (map === this.map) return true;
    if (JSON.stringify(map) !== JSON.stringify(this.map)) return false;
    this.map = map;
    return true;
  }

  parts(): Object3D[] {
    return [this.floors, this.blocks, this.doors.group];
  }

  remove(): void {
    for (const mesh of [this.floors, this.blocks]) {
      mesh.removeFromParent();
      mesh.dispose();
    }
    this.doors.remove();
  }

  /** Answers whether blocks are still on their way up or down. */
  show(scene: Scene, towards: Vector3, elapsed: number): boolean {
    const { map } = this;
    const lit = tileSet(map, scene.visible);
    const { tiles: before, part } = scene.fading ?? { tiles: [], part: 1 };
    const wasLit = tileSet(map, before);
    const lightOf = (index: number) => {
      const now = lit.has(index) ? part : 0;
      const light = wasLit.has(index) ? now + 1 - part : now;
      return DIM + (1 - DIM) * light;
    };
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
    const cutting = this.cut(hiding, this.isNew ? CUTTING : elapsed);
    this.isNew = false;
    const cutOf = ({ level, index }: Pick<Box, "level" | "index">) =>
      this.cuts[level * map.width * map.height + index];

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

      color.copy(box.color).multiplyScalar(lightOf(index));
      if (tinted) {
        for (const tint of tints.get(index) ?? []) {
          color.lerp(tint.color, tint.alpha);
        }
      }
      mesh.setColorAt(at, color);
    };

    // What the squad is told of tiles is about the lowest level, until maps have a second.
    this.floorBoxes.forEach((box, at) => {
      const width =
        box.level > 0 ? FLOOR_WIDTH * (1 - cutOf(box)) : FLOOR_WIDTH;
      const size = { width, height: box.height };
      put(this.floors, at, box, size, box.level === 0);
    });
    this.blockBoxes.forEach((box, at) => {
      const cut = cutOf(box) * Math.max(0, box.height - CUT_HEIGHT);
      const size = { width: 1, height: box.height - cut };
      put(this.blocks, at, box, size, false);
    });
    this.doors.show(scene.doors, map.width, lightOf, (index) =>
      cutOf({ level: 0, index }),
    );
    for (const mesh of [this.floors, this.blocks]) {
      mesh.instanceMatrix.needsUpdate = true;
      if (mesh.instanceColor) mesh.instanceColor.needsUpdate = true;
    }
    return cutting;
  }

  /** Moves every cut on. Answers whether one of them is not there yet. */
  private cut(hiding: Set<number>[], elapsed: number): boolean {
    const { cuts, map } = this;
    const change = elapsed / CUTTING;
    const size = map.width * map.height;
    let cutting = false;
    for (let at = 0; at < cuts.length; at++) {
      const goal = hiding[Math.floor(at / size)].has(at % size) ? 1 : 0;
      if (cuts[at] === goal) continue;
      cuts[at] = clamp(cuts[at] + (goal === 1 ? change : -change));
      if (cuts[at] !== goal) cutting = true;
    }
    return cutting;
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

    if (level === 0 && this.doors.has(place.index)) return;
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
