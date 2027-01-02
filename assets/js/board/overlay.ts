import type { Eye, Point } from "./eye";
import {
  FIGURE_HEIGHT,
  KNOWN_COLOR,
  type Mark,
  type Scene,
  SIDE_COLORS,
  type Sound,
} from "./scene";
import type { Side, Tile } from "./wire";

/** In tiles. From one of the arrows of a trail to the next. */
const TRAIL_ARROWS = 0.7;
/** In tiles. Of the mark where somebody really stands whose plan is walked. */
const PLACE = 0.36;
/** In tiles. Of the rings of a shot that was heard: as they begin, and when they have spread. */
const SPREADING = { first: 0.3, last: 5 };
/** How much later each of them sets off, next to the time that all take together. */
const LATER = [0, 0.18, 0.36];
/** In tiles. Of the mark that stays: discs that lie on each other. */
const STAYING = [0.9, 0.55, 0.28];
/** How strongly each is drawn, and what is left of that in the turn after. */
const SOUND_ALPHA = 0.45;
const OLDER = 0.4;
/**
 * What lies over the 3D scene: marks and texts, which keep their size at every zoom and are
 * never hidden by a block.
 */
export function drawOverlay(
  context: CanvasRenderingContext2D,
  eye: Eye,
  scene: Scene,
): void {
  context.lineJoin = "round";
  context.textAlign = "center";
  context.textBaseline = "middle";

  context.fillStyle = KNOWN_COLOR;
  context.strokeStyle = KNOWN_COLOR;
  context.globalAlpha = 0.95;
  for (const piece of scene.trails.flatMap(({ pieces }) => pieces)) {
    drawTrailArrows(context, eye, piece);
  }
  for (const sound of scene.sounds) drawSound(context, eye, sound);
  const you = scene.pawns.find((pawn) => pawn.you);
  if (you?.really) {
    context.globalAlpha = 0.5;
    context.fillStyle = "#ffffff";
    circle(context, eye, you.really, PLACE);
    context.fill();
  }
  context.globalAlpha = 1;

  for (const { tile, label } of scene.bodies) {
    write(context, label, middle(eye, tile), "#999999");
  }
  for (const { id, tile, label } of scene.ghosts) {
    // It has its name as long as it is on its way out of sight.
    if (scene.pawns.some((pawn) => pawn.id === id)) continue;
    const { x, y } = middle(eye, tile, FIGURE_HEIGHT);
    write(context, label, { x, y: y - 10 }, "#bbbbbb");
  }
  for (const pawn of scene.pawns) {
    const { x, y } = middle(eye, pawn.at, FIGURE_HEIGHT);
    if (pawn.really) {
      context.globalAlpha = pawn.motion?.alpha ?? 1;
      write(context, pawn.label, { x, y: y - 10 }, labelColor(pawn.side));
      continue;
    }
    context.globalAlpha = pawn.motion?.alpha ?? 1;
    const width = 32;
    context.fillStyle = "#000000";
    context.fillRect(x - width / 2 - 1, y - 9, width + 2, 6);
    context.fillStyle = "#6fdc6f";
    const filled = (width * pawn.health) / scene.maxHealth;
    context.fillRect(x - width / 2, y - 8, filled, 4);
    write(context, pawn.label, { x, y: y - 17 }, labelColor(pawn.side));
  }
  context.globalAlpha = 1;
  drawMarks(context, eye, scene.marks);
}

/** Lighter than the figure, because letters are thin. */
function labelColor(side: Side): string {
  return `color-mix(in srgb, ${SIDE_COLORS[side]} 70%, white)`;
}

function middle(eye: Eye, [x, y]: Tile, height = 0): Point {
  return eye.project(x + 0.5, y + 0.5, height);
}

/** Counted from where it begins, so that they stay where they are as it gets longer. */
function drawTrailArrows(
  context: CanvasRenderingContext2D,
  eye: Eye,
  piece: Tile[],
): void {
  let next = TRAIL_ARROWS / 2;
  for (const [index, [x2, y2]] of piece.entries()) {
    if (index === 0) continue;
    const [x1, y1] = piece[index - 1];
    const length = Math.hypot(x2 - x1, y2 - y1);
    for (; next < length; next += TRAIL_ARROWS) {
      const [ux, uy] = [(x2 - x1) / length, (y2 - y1) / length];
      const at = (ahead: number, aside: number) =>
        eye.project(
          x1 + 0.5 + ux * (next + ahead) - uy * aside,
          y1 + 0.5 + uy * (next + ahead) + ux * aside,
        );
      context.beginPath();
      for (const { x, y } of [at(0.16, 0), at(-0.1, 0.14), at(-0.1, -0.14)]) {
        context.lineTo(x, y);
      }
      context.fill();
    }
    next -= length;
  }
}

/** A circle on the ground, around the middle of a tile. */
function circle(
  context: CanvasRenderingContext2D,
  eye: Eye,
  [x, y]: Tile,
  radius: number,
): void {
  context.beginPath();
  for (let corner = 0; corner < 32; corner++) {
    const angle = (corner * Math.PI) / 16;
    const at = eye.project(
      x + 0.5 + radius * Math.cos(angle),
      y + 0.5 + radius * Math.sin(angle),
    );
    context.lineTo(at.x, at.y);
  }
  context.closePath();
}

/** Discs that stay, or rings that spread. */
function drawSound(
  context: CanvasRenderingContext2D,
  eye: Eye,
  { tile, spread, isOld }: Sound,
): void {
  if (spread === null) {
    context.globalAlpha = SOUND_ALPHA * (isOld ? OLDER : 1);
    for (const radius of STAYING) {
      circle(context, eye, tile, radius);
      context.fill();
    }
    return;
  }
  const { first, last } = SPREADING;
  for (const later of LATER) {
    const part = (spread - later) / (1 - Math.max(...LATER));
    if (part <= 0 || part >= 1) continue;
    context.globalAlpha = 1 - part * part;
    context.lineWidth = 7 - 4 * part;
    circle(context, eye, tile, first + (last - first) * Math.sqrt(part));
    context.stroke();
  }
}

/** Texts below their tiles, one under the other where a tile has several. */
function drawMarks(
  context: CanvasRenderingContext2D,
  eye: Eye,
  marks: Mark[],
): void {
  const counts = new Map<string, number>();
  for (const { tile, text, color } of marks) {
    const count = counts.get(tile.join()) ?? 0;
    counts.set(tile.join(), count + 1);
    const { x, y } = middle(eye, tile);
    write(context, text, { x, y: y + 20 + 15 * count }, color, 13);
  }
}

function write(
  context: CanvasRenderingContext2D,
  text: string,
  { x, y }: Point,
  color: string,
  size = 12,
): void {
  context.font = `bold ${size}px system-ui, sans-serif`;
  context.strokeStyle = "#000000";
  context.lineWidth = 3;
  context.strokeText(text, x, y);
  context.fillStyle = color;
  context.fillText(text, x, y);
}
