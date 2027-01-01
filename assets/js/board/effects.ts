import {
  BoxGeometry,
  type BufferGeometry,
  type Camera,
  CircleGeometry,
  Group,
  Mesh,
  MeshBasicMaterial,
  Shape,
  ShapeGeometry,
  Vector3,
} from "three";
import { FIGURE_HEIGHT, type Flight, type Scene } from "./scene";
import { clamp } from "./tracks";
import type { Tile } from "./wire";

const CHEST = 0.62 * FIGURE_HEIGHT;
/** How long things last, in steps. */
const MUZZLE_FLASH = 0.16;
const BURST = 0.4;
const PUFF = 0.7;
/** In tiles. */
const TRACER = 1.6;
/** How far from the middle of the tile a miss lands, to go past whoever stands there. */
const ASIDE = 0.33;

const BEAM = new BoxGeometry(1, 1, 1).translate(0, 0, -0.5);
const DISC = new CircleGeometry(1, 20);
const STAR = new ShapeGeometry(starOf(7));

/** What shots look like: a flash, a tracer, and a burst or a puff where they land. */
export class Effects {
  readonly group = new Group();
  private readonly pool: Mesh<BufferGeometry, MeshBasicMaterial>[] = [];
  private used = 0;

  show(
    scene: Scene,
    camera: Camera,
    muzzleOf: (id: number) => Vector3 | null,
  ): void {
    this.used = 0;
    for (const flight of scene.shots) this.fly(flight, scene, camera, muzzleOf);
    for (const spare of this.pool.slice(this.used)) spare.visible = false;
  }

  private fly(
    { shooter, from, to, target, hit, age, travel }: Flight,
    scene: Scene,
    camera: Camera,
    muzzleOf: (id: number) => Vector3 | null,
  ): void {
    // An end that was not seen is not hinted at.
    const start =
      from && ((shooter !== null && muzzleOf(shooter)) || above(from, CHEST));
    if (start && age < MUZZLE_FLASH) {
      const left = 1 - age / MUZZLE_FLASH;
      this.sprite(STAR, "#ffd24a", start, 0.14 + 0.16 * left, 1, camera);
      this.sprite(DISC, "#ffffff", start, 0.1 * left, 1, camera);
    }
    if (!to) return;

    const end = hit
      ? above(placeOf(scene, target) ?? to, CHEST)
      : above(to, 0.08).add(asideOf(from, to));
    if (start && age < travel) this.tracer(start, end, age / travel);
    const landed = age - travel;
    if (landed < 0) return;
    if (hit) {
      const part = landed / BURST;
      if (part >= 1) return;
      const size = 0.2 + 0.25 * Math.sqrt(part);
      this.sprite(STAR, "#ff4a3d", end, size, 1 - part, camera);
      this.sprite(STAR, "#fff1c9", end, 0.55 * size, 1 - part, camera);
    } else {
      const part = landed / PUFF;
      if (part >= 1) return;
      for (const [x, y, size] of PUFFS) {
        const at = end.clone();
        at.x += x * (0.4 + part);
        at.y += y * (0.5 + part);
        at.z -= x * (0.4 + part);
        const grown = size * (0.5 + 0.8 * Math.sqrt(part));
        this.sprite(DISC, "#c3c9d4", at, grown, 0.75 * (1 - part), camera);
      }
    }
  }

  /** Its head leaves the muzzle at 0 and lands at 1. */
  private tracer(start: Vector3, end: Vector3, part: number): void {
    const way = end.clone().sub(start);
    const length = way.length();
    const head = start.clone().addScaledVector(way, clamp(part + 0.15));
    const long = Math.min(TRACER, head.distanceTo(start), length);
    for (const [width, color, opacity] of BEAMS) {
      const beam = this.take(BEAM, color, opacity);
      beam.position.copy(head);
      beam.lookAt(end.clone().addScaledVector(way, 1));
      beam.scale.set(width, width, long);
    }
  }

  /** It is turned to whoever looks. */
  private sprite(
    geometry: BufferGeometry,
    color: string,
    at: Vector3,
    size: number,
    opacity: number,
    camera: Camera,
  ): void {
    const sprite = this.take(geometry, color, opacity);
    sprite.position.copy(at);
    sprite.quaternion.copy(camera.quaternion);
    sprite.scale.setScalar(size);
  }

  private take(
    geometry: BufferGeometry,
    color: string,
    opacity: number,
  ): Mesh<BufferGeometry, MeshBasicMaterial> {
    let mesh = this.pool[this.used];
    if (!mesh) {
      // Never hidden by a block or by the one who shoots.
      const material = new MeshBasicMaterial({
        transparent: true,
        depthTest: false,
      });
      mesh = new Mesh(geometry, material);
      this.pool.push(mesh);
      this.group.add(mesh);
    }
    mesh.renderOrder = 10 + this.used;
    mesh.visible = true;
    mesh.geometry = geometry;
    mesh.material.color.set(color);
    mesh.material.opacity = opacity;
    this.used++;
    return mesh;
  }
}

/** Width, colour, and opacity: a glow, and a core in it. */
const BEAMS: [number, string, number][] = [
  [0.09, "#ffb52e", 0.45],
  [0.035, "#fff7d6", 1],
];

/** To the side, up, and how big. */
const PUFFS: [number, number, number][] = [
  [0, 0.12, 0.2],
  [0.14, 0.05, 0.14],
  [-0.13, 0.08, 0.15],
];

function above([x, y]: Tile, height: number): Vector3 {
  return new Vector3(x + 0.5, height, y + 0.5);
}

/** Whoever was hit may still be between two tiles. */
function placeOf({ pawns, bodies }: Scene, id: number | null): Tile | null {
  const pawn = pawns.find((other) => other.id === id);
  return pawn?.at ?? bodies.find((other) => other.id === id)?.fall?.at ?? null;
}

function asideOf(from: Tile | null, to: Tile): Vector3 {
  const [dx, dy] = from ? [to[0] - from[0], to[1] - from[1]] : [1, 1];
  const length = Math.hypot(dx, dy) || 1;
  return new Vector3((-dy / length) * ASIDE, 0, (dx / length) * ASIDE);
}

/** With points at 1 from its middle. */
function starOf(points: number): Shape {
  const shape = new Shape();
  for (let corner = 0; corner < 2 * points; corner++) {
    const angle = (corner * Math.PI) / points;
    const reach = corner % 2 === 0 ? 1 : 0.38;
    shape.lineTo(reach * Math.sin(angle), reach * Math.cos(angle));
  }
  return shape;
}
