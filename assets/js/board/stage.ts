import {
  AmbientLight,
  BoxGeometry,
  Color,
  DirectionalLight,
  Group,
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
import { Pane } from "./panes";
import {
  BACKGROUND,
  LEVEL_HEIGHT,
  type Scene,
  type SceneCone,
  type Tint,
  tileSet,
} from "./scene";
import { clamp } from "./tracks";
import type { Door, GameMap, Tile } from "./wire";

/** How much of its colour something keeps that nobody of the squad sees. */
const DIM = 0.3;
/** Of a floor. What is left of the tile is the grid. */
const FLOOR_WIDTH = 0.96;
const FLOOR_DEPTH = 0.1;
/** Milliseconds in which a block that would hide somebody turns clear. */
const CLEARING = 180;
/** How much of its colour a cone puts on the ground that it fills: arming, armed, and as it fires. */
const ARMING = 0.24;
const ARMED = 0.42;
const FIRING = 0.8;

interface Box {
  x: number;
  y: number;
  /** Index of the tile in its level. */
  index: number;
  level: number;
  /** Where its bottom is, how high it is, and how wide. */
  base: number;
  height: number;
  width: number;
  color: Color;
}

/**
 * The board and the characters in 3D.
 *
 * What would hide a character, a ghost, a body, the end of a plan, or the tile under the
 * mouse from the camera turns clear, and keeps its outline.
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
    const clearing = this.layout.show(scene, eye.towards, elapsed);
    this.figures.show(scene);
    this.effects.show(scene, eye.camera, (id) => this.figures.muzzleOf(id));

    // Turns with the view, so that the two sides of a block that are seen always differ.
    const { x, y, z } = eye.towards;
    this.light.position.set(x - 0.9 * z, 2.4 * y, z + 0.9 * x);
    this.renderer.render(this.world, eye.camera);

    const moving = clearing || scene.playing === true;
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
  private readonly panes = new Group();
  /** By the index of their block, from when it was clear for the first time. */
  private readonly paneOf = new Map<number, Pane>();
  /** The floors of the lowest level, which hide nothing, and all other boxes. */
  private readonly floorBoxes: Box[] = [];
  private readonly blockBoxes: Box[] = [];
  private readonly doors: Doors;
  /** By level and tile, how clear what is there has become, from 0 to 1. */
  private readonly clear: Float32Array;
  /** By level and tile, how high it reaches. */
  private readonly tops: Float32Array;
  private isNew = true;

  constructor(
    private map: GameMap,
    doors: Door[],
  ) {
    this.doors = new Doors(map, doors);
    this.clear = new Float32Array(map.levels.length * map.width * map.height);
    this.tops = new Float32Array(this.clear.length);
    map.levels.forEach((rows, level) => {
      rows.forEach((row, y) => {
        [...row].forEach((char, x) => {
          this.addTile(char, x, y, level);
        });
      });
    });
    this.floors = boxes(this.floorBoxes);
    this.blocks = boxes(this.blockBoxes);
  }

  /** The same map comes anew with each planning phase, and is compared once. */
  isOf(map: GameMap): boolean {
    if (map === this.map) return true;
    if (JSON.stringify(map) !== JSON.stringify(this.map)) return false;
    this.map = map;
    return true;
  }

  parts(): Object3D[] {
    return [this.floors, this.blocks, this.panes, this.doors.group];
  }

  remove(): void {
    for (const mesh of [this.floors, this.blocks]) {
      mesh.removeFromParent();
      mesh.dispose();
    }
    this.panes.removeFromParent();
    for (const pane of this.paneOf.values()) pane.dispose();
    this.doors.remove();
  }

  /** Answers whether blocks are still turning clear, or back. */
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
    for (const { tiles, color, alpha } of [
      ...scene.tints,
      ...scene.cones.flatMap(tintsOf),
    ]) {
      const tint = { color: new Color(color), alpha };
      for (const index of tileSet(map, tiles)) {
        const others = tints.get(index);
        if (others) others.push(tint);
        else tints.set(index, [tint]);
      }
    }
    const hiding = this.hiding(targetsOf(scene), towards);
    const clearing = this.turnClear(hiding, this.isNew ? CLEARING : elapsed);
    this.isNew = false;

    // What the squad is told of tiles is about the lowest level, until maps have a second.
    const color = new Color();
    this.floorBoxes.forEach((box, at) => {
      color.copy(box.color).multiplyScalar(lightOf(box.index));
      for (const tint of tints.get(box.index) ?? []) {
        color.lerp(tint.color, tint.alpha);
      }
      this.floors.setColorAt(at, color);
    });
    this.blockBoxes.forEach((box, at) => {
      color.copy(box.color).multiplyScalar(lightOf(box.index));
      const clear = this.clear[this.placeOf(box)];
      const pane = this.paneOf.get(at) ?? (clear > 0 ? this.addPane(at) : null);
      if (pane) {
        pane.group.visible = clear > 0;
        pane.show(color, clear);
        // It stands in for the block.
        this.blocks.setMatrixAt(at, clear > 0 ? NOTHING : matrixOf(box));
      }
      this.blocks.setColorAt(at, color);
    });
    this.blocks.instanceMatrix.needsUpdate = true;
    this.doors.show(
      scene.doors,
      map.width,
      lightOf,
      (index) => this.clear[index],
    );
    for (const { instanceColor } of [this.floors, this.blocks]) {
      if (instanceColor) instanceColor.needsUpdate = true;
    }
    return clearing;
  }

  /** Answers whether something is not there yet. */
  private turnClear(hiding: Set<number>, elapsed: number): boolean {
    const { clear } = this;
    const change = elapsed / CLEARING;
    let clearing = false;
    for (let place = 0; place < clear.length; place++) {
      const goal = hiding.has(place) ? 1 : 0;
      if (clear[place] === goal) continue;
      clear[place] = clamp(clear[place] + (goal === 1 ? change : -change));
      if (clear[place] !== goal) clearing = true;
    }
    return clearing;
  }

  private addPane(at: number): Pane {
    const { x, y, level, base, height, width } = this.blockBoxes[at];
    const pane = new Pane((dx, dy) =>
      this.blockBoxes.some(
        (other) =>
          other.x === x + dx &&
          other.y === y + dy &&
          other.level === level &&
          other.base === base &&
          other.height === height,
      ),
    );
    pane.group.scale.set(width, height, width);
    pane.group.position.set(x + 0.5, base + height / 2, y + 0.5);
    this.paneOf.set(at, pane);
    this.panes.add(pane.group);
    return pane;
  }

  private placeOf({ level, index }: Pick<Box, "level" | "index">): number {
    return level * this.map.width * this.map.height + index;
  }

  private addTile(char: string, x: number, y: number, level: number): void {
    const { palette, types, width } = this.map;
    // What the palette does not name is a gap.
    const kind = palette[char];
    if (!kind) return;

    const place = { x, y, index: y * width + x, level };
    const ground = level * LEVEL_HEIGHT;
    const floor = {
      ...place,
      base: ground - FLOOR_DEPTH,
      height: FLOOR_DEPTH,
      width: FLOOR_WIDTH,
      color: new Color(types[kind.terrain].colour),
    };
    (level === 0 ? this.floorBoxes : this.blockBoxes).push(floor);

    let base = ground;
    for (const id of [kind.terrain, kind.object]) {
      if (id === null || types[id].height === 0) continue;
      const height = (types[id].height * LEVEL_HEIGHT) / 4;
      const color = new Color(types[id].colour);
      const isDoor = level === 0 && this.doors.has(place.index);
      if (!isDoor) {
        this.blockBoxes.push({ ...place, base, height, width: 1, color });
      }
      base += height;
    }
    // A floor hides what is below it, and the way to the camera is looked at in steps.
    this.tops[this.placeOf(place)] = level === 0 ? base : base + FLOOR_DEPTH;
  }

  /** The places where something stands between any part of the targets and the camera. */
  private hiding(targets: Tile[], towards: Vector3): Set<number> {
    const { map } = this;
    const hiding = new Set<number>();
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
          const place = this.placeOf({
            level,
            index: row * map.width + column,
          });
          if (at.y < this.tops[place]) hiding.add(place);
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
    ...scene.pawns.flatMap(({ at, really }) => (really ? [at, really] : [at])),
    ...scene.ghosts.map(({ tile }) => tile),
    ...scene.bodies.map(({ tile }) => tile),
    ...scene.ways.flatMap(({ tiles }) => tiles.slice(-1)),
    ...(scene.hover ? [scene.hover] : []),
  ];
}

/** One for each tile, because it fills from whoever aims it outwards. */
function tintsOf(cone: SceneCone): Tint[] {
  const { from, tiles, color, filled, armed, alpha, flash } = cone;
  const steady = ARMING + (ARMED - ARMING) * armed;
  const full = alpha * (steady + (FIRING - steady) * flash);
  const far = tiles.map(([x, y]) => Math.hypot(x - from[0], y - from[1]));
  const front = filled * Math.max(...far);
  return tiles.flatMap((tile, index) => {
    const part = clamp(front - far[index] + 1);
    return part > 0 ? [{ tiles: [tile], color, alpha: full * part }] : [];
  });
}

const BOX = new BoxGeometry();
const BOX_MATERIAL = new MeshLambertMaterial();
const NOTHING = new Matrix4().makeScale(0, 0, 0);

function matrixOf({ x, y, base, height, width }: Box): Matrix4 {
  return new Matrix4()
    .makeScale(width, height, width)
    .setPosition(x + 0.5, base + height / 2, y + 0.5);
}

function boxes(all: Box[]): InstancedMesh {
  const mesh = new InstancedMesh(BOX, BOX_MATERIAL, all.length);
  all.forEach((box, at) => {
    mesh.setMatrixAt(at, matrixOf(box));
  });
  // Its bounds are those of a single box.
  mesh.frustumCulled = false;
  return mesh;
}
