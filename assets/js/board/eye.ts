import { OrthographicCamera, Plane, Raycaster, Vector2, Vector3 } from "three";
import { LEVEL_HEIGHT } from "./scene";
import type { Tile } from "./wire";

/** In CSS pixels, from the top left of the canvas. */
export interface Point {
  x: number;
  y: number;
}

/** A canvas, and how much of its top is covered by something else. */
export interface Area {
  width: number;
  height: number;
  top: number;
}

const ELEVATION = (40 * Math.PI) / 180;
/** Farther than any map is wide, so that nothing is behind the camera. */
const DISTANCE = 500;
/** Pixels for the side of a tile. */
const CLOSE = 64;
const CLOSEST = 160;

/**
 * The camera: where it looks, how close, and from which side. Tile [x, y] spans from
 * (x, y) to (x + 1, y + 1) on the ground, and heights are in tiles too.
 */
export class Eye {
  readonly camera = new OrthographicCamera(-1, 1, 1, -1, 0, 2 * DISTANCE);
  /** From the scene towards the camera, of length 1. */
  readonly towards = new Vector3();
  private readonly target = new Vector3();
  private readonly raycaster = new Raycaster();
  private readonly ground = new Plane(new Vector3(0, 1, 0), 0);
  private area: Area = { width: 1, height: 1, top: 0 };
  private map = { width: 1, height: 1, levels: 1 };
  private quarter = 0;
  private scale = CLOSE;

  setArea(area: Area): void {
    this.area = area;
    this.update();
  }

  setMap(width: number, height: number, levels: number): void {
    this.map = { width, height, levels };
    this.update();
  }

  /** From which side it looks, in quarter turns. */
  get side(): number {
    return this.quarter;
  }

  setSide(quarter: number): void {
    this.quarter = quarter;
    this.update();
  }

  centre(x: number, y: number): void {
    this.target.set(x, 0, y);
    this.update();
  }

  /** Moves the board by so many pixels. */
  drag(dx: number, dy: number): void {
    this.keep({ x: 0, y: 0 }, () => ({ x: dx, y: dy }));
  }

  /** What is under the point stays there. */
  zoom(factor: number, at: Point): void {
    this.keep(at, () => {
      this.scale *= factor;
      this.update();
      return at;
    });
  }

  fit(): void {
    this.scale = 0;
    this.update();
  }

  showsAll(): boolean {
    return this.scale <= this.fitting();
  }

  /** Where a point of the board is on the canvas. */
  project(x: number, y: number, height = 0): Point {
    const { width, height: tall } = this.area;
    const point = new Vector3(x, height, y).project(this.camera);
    return { x: ((point.x + 1) / 2) * width, y: ((1 - point.y) / 2) * tall };
  }

  /** The point of the ground that is drawn at a point of the canvas. */
  groundAt({ x, y }: Point): Point {
    const { width, height } = this.area;
    const spot = new Vector2((2 * x) / width - 1, 1 - (2 * y) / height);
    this.raycaster.setFromCamera(spot, this.camera);
    const hit = new Vector3();
    this.raycaster.ray.intersectPlane(this.ground, hit);
    return { x: hit.x, y: hit.z };
  }

  /** The tile whose ground is at a point, no matter what stands in front of it. */
  pick(point: Point): Tile | null {
    const ground = this.groundAt(point);
    const x = Math.floor(ground.x);
    const y = Math.floor(ground.y);
    const inside =
      x >= 0 && y >= 0 && x < this.map.width && y < this.map.height;
    return inside ? [x, y] : null;
  }

  /** The corners of what is in view, leaving out what is covered. */
  frame(): Point[] {
    const { width, height, top } = this.area;
    return [
      { x: 0, y: top },
      { x: width, y: top },
      { x: width, y: height },
      { x: 0, y: height },
    ].map((corner) => this.groundAt(corner));
  }

  /** Brings what is on the ground at `from` to the point that `change` answers. */
  private keep(from: Point, change: () => Point): void {
    const before = this.groundAt(from);
    const after = this.groundAt(change());
    this.target.x += before.x - after.x;
    this.target.z += before.y - after.y;
    this.update();
  }

  /** The scale at which the whole map is in view. */
  private fitting(): number {
    const { width, height, top } = this.area;
    const across = (this.map.width + this.map.height) * Math.SQRT1_2;
    const rise = this.map.levels * LEVEL_HEIGHT * Math.cos(ELEVATION);
    const down = across * Math.sin(ELEVATION) + 2 * rise;
    return Math.min(CLOSE, width / across, (height - top) / down);
  }

  private update(): void {
    const { camera, target, towards, map } = this;
    const least = this.fitting();
    this.scale = Math.min(CLOSEST, Math.max(least, this.scale));
    if (this.scale === least) target.set(map.width / 2, 0, map.height / 2);
    target.x = Math.min(map.width, Math.max(0, target.x));
    target.z = Math.min(map.height, Math.max(0, target.z));

    const { width, height, top } = this.area;
    const middle = (top + height) / 2;
    camera.left = -width / 2 / this.scale;
    camera.right = width / 2 / this.scale;
    camera.top = middle / this.scale;
    camera.bottom = (middle - height) / this.scale;
    camera.updateProjectionMatrix();

    const angle = ((1 + 2 * this.quarter) * Math.PI) / 4;
    const flat = Math.cos(ELEVATION);
    towards.set(
      Math.sin(angle) * flat,
      Math.sin(ELEVATION),
      Math.cos(angle) * flat,
    );
    camera.position.copy(target).addScaledVector(towards, DISTANCE);
    camera.lookAt(target);
    camera.updateMatrixWorld();
  }
}
