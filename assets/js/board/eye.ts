import { OrthographicCamera, Plane, Raycaster, Vector2, Vector3 } from "three";
import { LEVEL_HEIGHT } from "./scene";
import { clamp, smooth } from "./tracks";
import type { Tile } from "./wire";

/** In CSS pixels, from the top left of the canvas. */
export interface Point {
  x: number;
  y: number;
}

export interface Area {
  width: number;
  height: number;
  /** Of the height, how much lies under the box at the bottom. */
  covered: number;
}

const ELEVATION = (40 * Math.PI) / 180;
/** Farther than any map is wide, so that nothing is behind the camera. */
const DISTANCE = 500;
/** Pixels for the side of a tile. */
const CLOSE = 80;
const CLOSEST = 160;
/** Milliseconds for a quarter turn. */
const TURNING = 330;
/** Pixels in a millisecond, while a key is held. */
const SPEED = 0.9;
/** Milliseconds in which most of a change is done: of the speed, and of the place. */
const GATHER = 70;
const SETTLE = 110;
const FOLLOW = 400;
/** Part of the canvas at each edge that counts as out of view for whom it follows. */
const EDGE = 0.12;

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
  private area: Area = { width: 1, height: 1, covered: 0 };
  private map = { width: 1, height: 1, levels: 1 };
  private quarter = 0;
  /** The quarter turns that are shown, while it turns to others. */
  private turned = 0;
  private turning: { from: number; since: number | null } | null = null;
  /** Which way the keys push, and how fast that moves the view now. */
  private push: Point = { x: 0, y: 0 };
  private speed: Point = { x: 0, y: 0 };
  /** Where it goes softly, and how close it gets on the way. Null keeps the scale. */
  private goal: (Point & { scale: number | null }) | null = null;
  private following: "not yet" | "since then" | "never" = "not yet";
  private followedSince = 0;
  private advancedAt: number | null = null;
  private scale = CLOSE;

  setArea(area: Area): void {
    this.area = area;
    this.update();
  }

  setMap(width: number, height: number, levels: number): void {
    this.map = { width, height, levels };
    this.update();
  }

  /** From which side it looks, or is about to, in quarter turns. */
  get side(): number {
    return this.quarter;
  }

  /** Swings round the middle of the view. */
  setSide(quarter: number): void {
    this.quarter = quarter;
    this.turning = { from: this.turned, since: null };
  }

  /** From the side that another one looks from at this moment. */
  turnLike(other: Eye): void {
    this.turned = other.turned;
    this.update();
  }

  /** Which way keys push the view, on the screen: to the right and down are 1. */
  steer(x: number, y: number): void {
    this.push = { x, y };
    if (x !== 0 || y !== 0) this.letGo();
  }

  /** Goes there softly, while `advance` is called. */
  moveTo(x: number, y: number): void {
    this.goal = { x, y, scale: null };
  }

  /** The same by hand, and back to the scale that it began with. */
  bringTo(x: number, y: number): void {
    this.goal = { x, y, scale: CLOSE };
  }

  /**
   * Moves on to this time. The view goes after `follow` from when it is out of view, until
   * there is nobody to follow or somebody moves the view. Answers whether anything moved
   * or still has to.
   */
  advance(now: number, follow: Tile | null): boolean {
    const elapsed = Math.min(100, now - (this.advancedAt ?? now));
    const moves = [
      this.turnOn(now),
      this.scrollOn(elapsed),
      this.moveOn(now, elapsed, follow),
    ];
    const moving = moves.includes(true);
    this.advancedAt = moving ? now : null;
    return moving;
  }

  /** At once. */
  centre(x: number, y: number): void {
    this.letGo();
    this.target.set(x, 0, y);
    this.update();
  }

  /** Moves the board by so many pixels. */
  drag(dx: number, dy: number): void {
    this.letGo();
    this.shift(dx, dy);
  }

  /** What is under the point stays there. */
  zoom(factor: number, at: Point): void {
    if (this.goal) this.goal.scale = null;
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

  /** Pixels for the side of a tile. */
  get tileSize(): number {
    return this.scale;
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

  /** The corners of what is in view. */
  frame(): Point[] {
    const { width, height } = this.area;
    return [
      { x: 0, y: 0 },
      { x: width, y: 0 },
      { x: width, y: height },
      { x: 0, y: height },
    ].map((corner) => this.groundAt(corner));
  }

  private turnOn(now: number): boolean {
    if (!this.turning) return false;
    const { from, since } = this.turning;
    const start = since ?? now;
    const part = (now - start) / TURNING;
    this.turning = part < 1 ? { from, since: start } : null;
    this.turned = from + (this.quarter - from) * smooth(part);
    this.update();
    return true;
  }

  private scrollOn(elapsed: number): boolean {
    const { push, speed } = this;
    const part = 1 - Math.exp(-elapsed / GATHER);
    speed.x += (push.x * SPEED - speed.x) * part;
    speed.y += (push.y * SPEED - speed.y) * part;
    const pushed = push.x !== 0 || push.y !== 0;
    if (!pushed && Math.hypot(speed.x, speed.y) < 0.01) {
      this.speed = { x: 0, y: 0 };
      return false;
    }
    this.shift(-speed.x * elapsed, -speed.y * elapsed);
    return true;
  }

  private moveOn(now: number, elapsed: number, follow: Tile | null): boolean {
    if (!follow) this.following = "not yet";
    else if (this.following === "not yet" && !this.isInView(follow)) {
      this.following = "since then";
      this.followedSince = now;
    }

    if (follow && this.following === "since then") {
      // It gathers speed too, so that the view does not set off with a jerk.
      const gathered = clamp((now - this.followedSince) / FOLLOW);
      const part = (1 - Math.exp(-elapsed / FOLLOW)) * gathered;
      this.approach({ x: follow[0] + 0.5, y: follow[1] + 0.5 }, part);
      return true;
    }
    if (!this.goal) return false;
    const before = this.target.clone();
    const zoomed = this.scale;
    const part = 1 - Math.exp(-elapsed / SETTLE);
    if (this.goal.scale !== null) {
      this.scale += (this.goal.scale - this.scale) * part;
    }
    this.approach(this.goal, part);
    // It may never get there, because the view stays on the map.
    const stands =
      elapsed > 0 &&
      before.distanceTo(this.target) < 0.002 &&
      Math.abs(this.scale - zoomed) < 0.05;
    if (stands) this.goal = null;
    return true;
  }

  private approach({ x, y }: Point, part: number): void {
    this.target.x += (x - this.target.x) * part;
    this.target.z += (y - this.target.z) * part;
    this.update();
  }

  private isInView([x, y]: Tile): boolean {
    const { width, height, covered } = this.area;
    const at = this.project(x + 0.5, y + 0.5);
    const across = at.x / width;
    const down = at.y / (height - covered);
    return Math.min(across, 1 - across, down, 1 - down) > EDGE;
  }

  /** Somebody moves the view by hand. */
  private letGo(): void {
    this.goal = null;
    this.following = "never";
  }

  private shift(dx: number, dy: number): void {
    this.keep({ x: 0, y: 0 }, () => ({ x: dx, y: dy }));
  }

  /** Brings what is on the ground at `from` to the point that `change` answers. */
  private keep(from: Point, change: () => Point): void {
    const before = this.groundAt(from);
    const after = this.groundAt(change());
    this.target.x += before.x - after.x;
    this.target.z += before.y - after.y;
    this.update();
  }

  /** The scale at which the whole map is in view, above the box at the bottom. */
  private fitting(): number {
    const { width, height, covered } = this.area;
    const across = (this.map.width + this.map.height) * Math.SQRT1_2;
    const rise = this.map.levels * LEVEL_HEIGHT * Math.cos(ELEVATION);
    const down = across * Math.sin(ELEVATION) + 2 * rise;
    return Math.min(CLOSE, width / across, (height - covered) / down);
  }

  private update(): void {
    const { camera, target, towards, map } = this;
    const least = this.fitting();
    this.scale = Math.min(CLOSEST, Math.max(least, this.scale));
    if (this.scale === least) target.set(map.width / 2, 0, map.height / 2);
    target.x = Math.min(map.width, Math.max(0, target.x));
    target.z = Math.min(map.height, Math.max(0, target.z));

    // What it looks at is in the middle of what the box leaves free.
    const { width, height, covered } = this.area;
    const above = (height - covered) / 2;
    camera.left = -width / 2 / this.scale;
    camera.right = width / 2 / this.scale;
    camera.top = above / this.scale;
    camera.bottom = (above - height) / this.scale;
    camera.updateProjectionMatrix();

    const angle = ((1 + 2 * this.turned) * Math.PI) / 4;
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
