import {
  BoxGeometry,
  type BufferGeometry,
  type Color,
  Mesh,
  MeshLambertMaterial,
} from "three";

/** Of a block that lets through what it would hide. */
const CLEAR = 0.28;

/** Whether a block like this one stands next to it, so far to the right and down. */
type Joins = (dx: number, dy: number) => boolean;

/** A block that can be seen through. */
export class Pane {
  readonly mesh: Mesh;
  // It never hides anything, whatever is drawn first.
  private readonly glass = new MeshLambertMaterial({
    transparent: true,
    depthWrite: false,
  });

  constructor(private readonly sides: BufferGeometry) {
    this.mesh = new Mesh(sides, this.glass);
  }

  /** A plain box. Those that stand side by side have no sides between them. */
  static ofBox(joins: Joins): Pane {
    return new Pane(sidesOf(joins));
  }

  /** `clear` is how far it is on its way to being clear, from 0 to 1. */
  show(color: Color, clear: number): void {
    this.glass.color.copy(color);
    this.glass.opacity = opacityOf(clear);
  }

  /** Three.js takes up a geometry again that is still drawn somewhere else. */
  dispose(): void {
    this.sides.dispose();
    this.glass.dispose();
  }
}

export function opacityOf(clear: number): number {
  return 1 - (1 - CLEAR) * clear;
}

/** A box of size 1 without its bottom, and without the sides that touch another block. */
function sidesOf(joins: Joins): BufferGeometry {
  const box = new BoxGeometry();
  const index = box.getIndex();
  if (!index) throw new Error("a box has an index");
  const open = [
    !joins(1, 0),
    !joins(-1, 0),
    true,
    false,
    !joins(0, 1),
    !joins(0, -1),
  ];
  const corners = box.groups.flatMap(({ start, count }, side) =>
    open[side] ? [...index.array.slice(start, start + count)] : [],
  );
  box.setIndex(corners);
  box.clearGroups();
  return box;
}
