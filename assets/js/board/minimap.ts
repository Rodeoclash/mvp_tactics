import { Eye, type Point } from "./eye";
import {
  BACKGROUND,
  KNOWN_COLOR,
  type Scene,
  SIDE_COLORS,
  tileSet,
} from "./scene";
import type { GameMap, Tile } from "./wire";

/** Hostiles are red here, because their own colour is that of the player. */
const DOTS = { ...SIDE_COLORS, hostile: KNOWN_COLOR };

/** The whole board from the side that the view looks from, so that its frame is upright. */
export class Minimap {
  private readonly canvas = document.createElement("canvas");
  private readonly context: CanvasRenderingContext2D;
  private readonly eye = new Eye();
  /** In CSS pixels. The page says how big its place is. */
  private width = 0;
  private height = 0;

  constructor(
    private readonly slot: HTMLElement,
    onPoint: (ground: Point) => void,
  ) {
    const context = this.canvas.getContext("2d");
    if (!context) throw new Error("the browser has no 2d canvas");
    this.context = context;
    this.canvas.className = "board-map";
    slot.append(this.canvas);

    const point = (event: PointerEvent) => {
      if ((event.buttons & 1) === 0) return;
      onPoint(this.eye.groundAt({ x: event.offsetX, y: event.offsetY }));
    };
    this.canvas.addEventListener("pointerdown", point);
    this.canvas.addEventListener("pointermove", point);
  }

  layOut(): void {
    this.width = this.slot.clientWidth;
    this.height = this.slot.clientHeight;
    this.canvas.width = this.width * window.devicePixelRatio;
    this.canvas.height = this.height * window.devicePixelRatio;
    this.eye.setArea({ width: this.width, height: this.height, covered: 0 });
  }

  remove(): void {
    this.canvas.remove();
  }

  draw(scene: Scene, view: Eye): void {
    const { context, eye } = this;
    const { map } = scene;
    eye.setMap(map.width, map.height, map.levels.length);
    eye.turnLike(view);
    eye.fit();

    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    context.fillStyle = BACKGROUND;
    context.fillRect(0, 0, this.width, this.height);

    this.drawTiles(scene);
    for (const { tile, isOld } of scene.sounds) {
      this.trace(circle(tile));
      context.globalAlpha = isOld ? 0.5 : 1;
      context.fillStyle = KNOWN_COLOR;
      context.fill();
    }
    context.globalAlpha = 1;
    for (const { tile } of scene.ghosts) {
      this.trace(circle(tile));
      context.strokeStyle = KNOWN_COLOR;
      context.lineWidth = 1.5;
      context.stroke();
    }
    for (const { at, really, side, you } of scene.pawns) {
      const color = you ? "#ffffff" : DOTS[side];
      this.trace(circle(really ?? at));
      context.fillStyle = color;
      context.fill();
      if (!really) continue;
      this.trace(circle(at));
      context.strokeStyle = color;
      context.lineWidth = 1.5;
      context.stroke();
    }

    this.trace(view.frame());
    context.strokeStyle = "#ffffff";
    context.lineWidth = 1;
    context.stroke();
  }

  private drawTiles({ map, visible, doors, glass }: Scene): void {
    const { context } = this;
    const lit = tileSet(map, visible);
    const open = tileSet(
      map,
      [
        ...doors.filter((door) => door.open),
        ...glass.filter(({ broken }) => broken),
      ].map(({ tile }) => tile),
    );
    for (let y = 0; y < map.height; y++) {
      for (let x = 0; x < map.width; x++) {
        const index = y * map.width + x;
        const color = topColor(map, x, y, open.has(index));
        if (!color) continue;
        context.fillStyle = color;
        context.globalAlpha = lit.has(index) ? 1 : 0.4;
        this.trace([
          { x, y },
          { x: x + 1, y },
          { x: x + 1, y: y + 1 },
          { x, y: y + 1 },
        ]);
        context.fill();
      }
    }
    context.globalAlpha = 1;
  }

  private trace(corners: Point[]): void {
    this.context.beginPath();
    for (const corner of corners) {
      const { x, y } = this.eye.project(corner.x, corner.y);
      this.context.lineTo(x, y);
    }
    this.context.closePath();
  }
}

/** Of what stands on a tile of the lowest level, or else of its ground. */
function topColor(
  { levels, palette, types }: GameMap,
  x: number,
  y: number,
  open: boolean,
): string | null {
  const kind = palette[levels[0][y][x]];
  if (!kind) return null;
  const { terrain, object } = kind;
  return types[object === null || open ? terrain : object].colour;
}

/** On the ground, a little wider than a tile, so that it is seen at this size. */
function circle([x, y]: Tile): Point[] {
  return Array.from({ length: 12 }, (_, corner) => {
    const angle = (corner * Math.PI) / 6;
    return {
      x: x + 0.5 + 0.8 * Math.cos(angle),
      y: y + 0.5 + 0.8 * Math.sin(angle),
    };
  });
}
