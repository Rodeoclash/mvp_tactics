import { Eye, type Point } from "./eye";
import { BACKGROUND, type Scene, SIDE_COLORS, tileSet } from "./scene";
import type { GameMap, Tile } from "./wire";

/** In CSS pixels, as in css/app.css. */
const WIDTH = 240;
const MAP_HEIGHT = 170;

/** The whole board from the side that the view looks from, so that its frame is upright. */
export class Minimap {
  private readonly canvas = document.createElement("canvas");
  private readonly context: CanvasRenderingContext2D;
  private readonly eye = new Eye();

  constructor(board: HTMLElement, onPoint: (ground: Point) => void) {
    const context = this.canvas.getContext("2d");
    if (!context) throw new Error("the browser has no 2d canvas");
    this.context = context;
    this.canvas.className = "board-map";
    board.append(this.canvas);
    this.eye.setArea({ width: WIDTH, height: MAP_HEIGHT });

    const point = (event: PointerEvent) => {
      if ((event.buttons & 1) === 0) return;
      onPoint(this.eye.groundAt({ x: event.offsetX, y: event.offsetY }));
    };
    this.canvas.addEventListener("pointerdown", point);
    this.canvas.addEventListener("pointermove", point);
  }

  layOut(): void {
    this.canvas.width = WIDTH * window.devicePixelRatio;
    this.canvas.height = MAP_HEIGHT * window.devicePixelRatio;
  }

  draw(scene: Scene, view: Eye): void {
    this.canvas.hidden = view.showsAll();
    if (this.canvas.hidden) return;

    const { context, eye } = this;
    const { map } = scene;
    eye.setMap(map.width, map.height, map.levels.length);
    eye.turnLike(view);
    eye.fit();

    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    context.fillStyle = BACKGROUND;
    context.fillRect(0, 0, WIDTH, MAP_HEIGHT);

    this.drawTiles(scene);
    for (const { tile, side } of scene.ghosts) {
      this.trace(circle(tile));
      context.strokeStyle = SIDE_COLORS[side];
      context.lineWidth = 1.5;
      context.stroke();
    }
    for (const { at, really, side, you } of scene.pawns) {
      const color = you ? "#ffffff" : SIDE_COLORS[side];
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

  private drawTiles({ map, visible, doors }: Scene): void {
    const { context } = this;
    const lit = tileSet(map, visible);
    const open = tileSet(
      map,
      doors.filter((door) => door.open).map(({ tile }) => tile),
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
