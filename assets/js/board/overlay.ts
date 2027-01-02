import { type Edge, edgesOf } from "./edges";
import type { Eye, Point } from "./eye";
import {
  FIGURE_HEIGHT,
  type Mark,
  type Scene,
  type SceneCone,
  SIDE_COLORS,
  SOUND_COLOR,
  type Sound,
  type Way,
} from "./scene";
import type { Side, Tile } from "./wire";

/** In tiles. Of the band of a trail, and from one of its arrows to the next. */
const TRAIL_WIDTH = 0.34;
const TRAIL_ARROWS = 0.7;
/** In tiles. Of the mark where somebody really stands whose plan is walked. */
const PLACE = 0.36;
/** In tiles. Of the rings of a shot that was heard: as they begin, and when they have spread. */
const SPREADING = { first: 0.3, last: 5 };
/** How much later each of them sets off, next to the time that all take together. */
const LATER = [0, 0.18, 0.36];
/** In tiles. Of the mark that stays: a disc, and rings around it. */
const STAYING = { disc: 0.28, rings: [0.55, 0.9] };
/** How strongly that is drawn, and what is left of it in the turn after. */
const SOUND_ALPHA = 0.95;
const OLDER = 0.4;
/** How strongly the ways of plans are drawn. */
const WAYS: Record<Way["kind"], number> = { own: 0.8, team: 0.5, offered: 0.6 };
/** Of the edge of what a move can reach: that of a step of moving in the panel. */
const REACH_COLOR = "#4d9bf0";

/**
 * What lies over the 3D scene: lines and texts, which keep their size at every zoom and are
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

  const { look } = scene;
  if (look) {
    drawKnown(context, eye, scene, look.known);
  } else {
    drawReach(context, eye, scene.reach);
    for (const trail of scene.trails) drawTrail(context, eye, trail);
    for (const cone of scene.cones) drawCone(context, eye, cone);
    for (const sound of scene.sounds) drawSound(context, eye, sound);
    for (const way of scene.ways) drawWay(context, eye, way);
  }
  for (const { really, you, side } of scene.pawns) {
    if (!really || (look && !you && !look.matePlaces)) continue;
    const color = you ? "#ffffff" : SIDE_COLORS[side];
    drawPlace(context, eye, really, color, !look);
  }
  if (!look) {
    if (scene.hover) outline(context, eye, scene.hover, "#ffffff", 2);
    if (scene.spot) outline(context, eye, scene.spot, "#ffe14d", 4);
  }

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
      write(context, pawn.label, { x, y: y - 10 }, "#ffffff");
      continue;
    }
    context.globalAlpha = pawn.motion?.alpha ?? 1;
    const width = 32;
    context.fillStyle = "#000000";
    context.fillRect(x - width / 2 - 1, y - 9, width + 2, 6);
    context.fillStyle = "#6fdc6f";
    const filled = (width * pawn.health) / scene.maxHealth;
    context.fillRect(x - width / 2, y - 8, filled, 4);
    write(context, pawn.label, { x, y: y - 17 }, "#ffffff");
  }
  context.globalAlpha = 1;
  drawMarks(context, eye, scene.marks);
}

function middle(eye: Eye, [x, y]: Tile, height = 0): Point {
  return eye.project(x + 0.5, y + 0.5, height);
}

/** What is known of enemies, on tiles that the stage has filled: which way they went, and shots. */
function drawKnown(
  context: CanvasRenderingContext2D,
  eye: Eye,
  { trails, sounds }: Scene,
  color: string,
): void {
  context.fillStyle = color;
  context.globalAlpha = 0.95;
  for (const piece of trails.flatMap(({ pieces }) => pieces)) {
    drawTrailArrows(context, eye, piece);
  }
  context.globalAlpha = 1;
  for (const sound of sounds) {
    if (sound.spread === null) fillSound(context, eye, sound, color);
    else drawSound(context, eye, sound, color);
  }
}

/** A band on the ground, with arrows on it that point the way somebody went. */
function drawTrail(
  context: CanvasRenderingContext2D,
  eye: Eye,
  trail: { side: Side; pieces: Tile[][] },
): void {
  const color = SIDE_COLORS[trail.side];
  context.lineCap = "round";
  for (const piece of trail.pieces) {
    context.globalAlpha = 0.4;
    context.strokeStyle = color;
    context.lineWidth = TRAIL_WIDTH * eye.tileSize;
    context.beginPath();
    for (const tile of piece) {
      const { x, y } = middle(eye, tile);
      context.lineTo(x, y);
    }
    context.stroke();
    context.globalAlpha = 0.95;
    context.fillStyle = color;
    drawTrailArrows(context, eye, piece);
  }
  context.lineCap = "butt";
  context.globalAlpha = 1;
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

/** A line through the middles of tiles, with a dot on each of them. */
function line(
  context: CanvasRenderingContext2D,
  eye: Eye,
  tiles: Tile[],
  dot: number,
): void {
  const points = tiles.map((tile) => middle(eye, tile));
  context.beginPath();
  for (const { x, y } of points) context.lineTo(x, y);
  context.stroke();
  for (const { x, y } of points) {
    context.beginPath();
    context.arc(x, y, dot, 0, 2 * Math.PI);
    context.fill();
  }
}

function drawWay(
  context: CanvasRenderingContext2D,
  eye: Eye,
  { tiles, color, kind }: Way,
): void {
  const offered = kind === "offered";
  context.globalAlpha = WAYS[kind];
  context.strokeStyle = color;
  context.fillStyle = color;
  context.lineWidth = kind === "own" ? 3 : 2;
  if (offered) context.setLineDash([6, 5]);
  line(context, eye, tiles, 2);
  const end = tiles.at(-1);
  if (offered && end) outline(context, eye, end, color, 2);
  context.setLineDash([]);
  context.globalAlpha = 1;
}

function drawReach(
  context: CanvasRenderingContext2D,
  eye: Eye,
  edges: Edge[],
): void {
  context.strokeStyle = REACH_COLOR;
  context.lineWidth = 2;
  strokeEdges(context, eye, edges);
}

function strokeEdges(
  context: CanvasRenderingContext2D,
  eye: Eye,
  edges: Edge[],
): void {
  context.beginPath();
  for (const [start, end] of edges) {
    const [from, to] = [eye.project(...start), eye.project(...end)];
    context.moveTo(from.x, from.y);
    context.lineTo(to.x, to.y);
  }
  context.stroke();
}

/** The edge of the tiles of a cone, heavier once it is armed. What a click would do is dashed. */
function drawCone(
  context: CanvasRenderingContext2D,
  eye: Eye,
  { tiles, color, armed, alpha, flash, offered }: SceneCone,
): void {
  context.globalAlpha = alpha;
  context.strokeStyle = color;
  context.lineWidth = 1.5 + 1.5 * armed + 2 * flash;
  const dash = eye.tileSize / 6;
  context.setLineDash(offered ? [dash, dash] : []);
  strokeEdges(context, eye, edgesOf(tiles));
  context.setLineDash([]);
  context.globalAlpha = 1;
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

/** Discs that lie on each other, where the other has rings. */
function fillSound(
  context: CanvasRenderingContext2D,
  eye: Eye,
  { tile, isOld }: Sound,
  color: string,
): void {
  context.fillStyle = color;
  context.globalAlpha = 0.45 * (isOld ? OLDER : 1);
  for (const radius of [...STAYING.rings, STAYING.disc]) {
    circle(context, eye, tile, radius);
    context.fill();
  }
  context.globalAlpha = 1;
}

function drawSound(
  context: CanvasRenderingContext2D,
  eye: Eye,
  { tile, spread, isOld }: Sound,
  color = SOUND_COLOR,
): void {
  context.strokeStyle = color;
  context.fillStyle = color;
  if (spread === null) {
    context.globalAlpha = SOUND_ALPHA * (isOld ? OLDER : 1);
    context.lineWidth = isOld ? 2 : 3.5;
    circle(context, eye, tile, STAYING.disc);
    context.fill();
    for (const radius of STAYING.rings) {
      circle(context, eye, tile, radius);
      context.stroke();
    }
  } else {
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
  context.globalAlpha = 1;
}

/** A disc on the ground. */
function drawPlace(
  context: CanvasRenderingContext2D,
  eye: Eye,
  tile: Tile,
  color: string,
  hasEdge: boolean,
): void {
  circle(context, eye, tile, PLACE);
  context.fillStyle = color;
  context.strokeStyle = color;
  context.lineWidth = 2;
  context.globalAlpha = hasEdge ? 0.25 : 0.5;
  context.fill();
  if (hasEdge) {
    context.globalAlpha = 0.6;
    context.stroke();
  }
  context.globalAlpha = 1;
}

function outline(
  context: CanvasRenderingContext2D,
  eye: Eye,
  [x, y]: Tile,
  color: string,
  width: number,
): void {
  context.beginPath();
  for (const corner of [
    eye.project(x, y),
    eye.project(x + 1, y),
    eye.project(x + 1, y + 1),
    eye.project(x, y + 1),
  ]) {
    context.lineTo(corner.x, corner.y);
  }
  context.closePath();
  context.strokeStyle = color;
  context.lineWidth = width;
  context.stroke();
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
