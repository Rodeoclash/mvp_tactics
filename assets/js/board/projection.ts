import type { Tile } from "./wire";

export interface Point {
  x: number;
  y: number;
}

/** Room above the map, in half tile heights, for blocks and labels at its far edge. */
const HEADROOM = 4;

/** Where tiles are on the canvas: diamonds twice as wide as they are high. */
export class Projection {
  /** Half the width and half the height of a tile, in CSS pixels. */
  readonly halfWidth: number;
  readonly halfHeight: number;
  private readonly originX: number;
  private readonly originY: number;

  constructor(
    private readonly columns: number,
    private readonly rows: number,
    area: { left: number; top: number; width: number; height: number },
  ) {
    const span = columns + rows;
    this.halfWidth = Math.max(
      1,
      Math.min(area.width / span, (2 * area.height) / (span + HEADROOM)),
    );
    this.halfHeight = this.halfWidth / 2;

    const spareX = area.width - span * this.halfWidth;
    const spareY = area.height - (span + HEADROOM) * this.halfHeight;
    this.originX = area.left + spareX / 2 + rows * this.halfWidth;
    this.originY = area.top + spareY / 2 + HEADROOM * this.halfHeight;
  }

  /** A point of the grid. Tile [x, y] spans from (x, y) to (x + 1, y + 1). */
  corner(x: number, y: number): Point {
    return {
      x: this.originX + (x - y) * this.halfWidth,
      y: this.originY + (x + y) * this.halfHeight,
    };
  }

  center([x, y]: Tile): Point {
    return this.corner(x + 0.5, y + 0.5);
  }

  /** The tile whose ground is at a point, no matter what is drawn over it. */
  pick(point: Point): Tile | null {
    const across = (point.x - this.originX) / this.halfWidth;
    const down = (point.y - this.originY) / this.halfHeight;
    const x = Math.floor((down + across) / 2);
    const y = Math.floor((down - across) / 2);
    const inside = x >= 0 && y >= 0 && x < this.columns && y < this.rows;
    return inside ? [x, y] : null;
  }
}
