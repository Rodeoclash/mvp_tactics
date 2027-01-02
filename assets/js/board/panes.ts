import {
  BoxGeometry,
  BufferGeometry,
  type Color,
  Float32BufferAttribute,
  Group,
  LineBasicMaterial,
  LineSegments,
  Mesh,
  MeshLambertMaterial,
} from "three";

/** Of a block that lets through what it would hide. */
const CLEAR = 0.28;
/** Of its outline, next to its own colour. */
const BRIGHTER = 1.9;

/** Whether a block like this one stands next to it, so far to the right and down. */
type Joins = (dx: number, dy: number) => boolean;

/** A block that can be seen through. */
export class Pane {
  readonly group = new Group();
  // It never hides anything, whatever is drawn first.
  private readonly glass = new MeshLambertMaterial({
    transparent: true,
    depthWrite: false,
  });
  private readonly line = new LineBasicMaterial({ transparent: true });

  constructor(
    private readonly sides: BufferGeometry,
    private readonly outline: BufferGeometry,
  ) {
    this.group.add(
      new Mesh(sides, this.glass),
      new LineSegments(outline, this.line),
    );
  }

  /** A plain box. Those that stand side by side have one outline together. */
  static ofBox(joins: Joins): Pane {
    return new Pane(sidesOf(joins), outlineOf(joins));
  }

  /** `clear` is how far it is on its way to being clear, from 0 to 1. */
  show(color: Color, clear: number, hasLines: boolean): void {
    this.glass.color.copy(color);
    this.glass.opacity = opacityOf(clear);
    this.line.color.copy(lineColor(color));
    this.line.opacity = clear;
    this.line.visible = hasLines;
  }

  /** Three.js takes up a geometry again that is still drawn somewhere else. */
  dispose(): void {
    this.sides.dispose();
    this.outline.dispose();
    this.glass.dispose();
    this.line.dispose();
  }
}

export function opacityOf(clear: number): number {
  return 1 - (1 - CLEAR) * clear;
}

export function lineColor(color: Color): Color {
  return color.clone().multiplyScalar(BRIGHTER);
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

/** The edges of such a box, without those that lie inside of a row of blocks. */
function outlineOf(joins: Joins): BufferGeometry {
  const points: number[] = [];
  for (const [dx, dy] of [
    [1, 0],
    [-1, 0],
    [0, 1],
    [0, -1],
  ]) {
    if (joins(dx, dy)) continue;
    for (const height of [-0.5, 0.5]) {
      for (const end of [-0.5, 0.5]) {
        points.push(dx / 2 + dy * end, height, dy / 2 + dx * end);
      }
    }
  }
  for (const dx of [-1, 1]) {
    for (const dy of [-1, 1]) {
      const beside = [joins(dx, 0), joins(0, dy)];
      const inner = beside.every(Boolean) && !joins(dx, dy);
      if (beside.some(Boolean) && !inner) continue;
      for (const height of [-0.5, 0.5]) points.push(dx / 2, height, dy / 2);
    }
  }
  const outline = new BufferGeometry();
  outline.setAttribute("position", new Float32BufferAttribute(points, 3));
  return outline;
}
