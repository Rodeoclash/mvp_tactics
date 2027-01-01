import type { Point, Projection } from "./projection";
import type { Body, Door, GameMap, Ghost, Shot, Side, Tile } from "./wire";

export interface Pawn {
  id: number;
  side: Side;
  /** In tiles. Between two of them while moving. */
  at: Tile;
  label: string;
  health: number;
  you: boolean;
}

export interface Tint {
  tiles: Tile[];
  color: string;
  alpha: number;
}

export interface Way {
  /** The tile it starts from, and then every tile entered. */
  tiles: Tile[];
  /** The step in which each of `tiles` is entered, the first one left out. */
  steps: number[];
  color: string;
  strong: boolean;
}

export interface Mark {
  tile: Tile;
  text: string;
  color: string;
}

/** All that one picture of the board shows. */
export interface Scene {
  map: GameMap;
  doors: Door[];
  visible: Tile[];
  squad: Side;
  maxHealth: number;
  tints: Tint[];
  pawns: Pawn[];
  bodies: (Body & { label: string })[];
  ghosts: (Ghost & { label: string })[];
  trails: { side: Side; pieces: Tile[][] }[];
  ways: Way[];
  shots: Shot[];
  marks: Mark[];
  /** The tile under the mouse. */
  hover: Tile | null;
  /** Where the character is at the step that is pointed at in the strip. */
  spot: Tile | null;
}

const BACKGROUND = "#14171c";
const SIDE_COLORS: Record<Side, string> = {
  a: "#4d9bf0",
  b: "#f0a13c",
  hostile: "#e5484d",
};

interface BlockLook {
  /** In half tile heights. Low enough that nothing behind is lost. */
  height: number;
  /** Top, left, and right face. */
  lit: [string, string, string];
  dim: [string, string, string];
}

const WALL: BlockLook = {
  height: 1.4,
  lit: ["#8d96a5", "#6a7280", "#565d69"],
  dim: ["#4b515b", "#3b4048", "#31353c"],
};
const COVER: BlockLook = {
  height: 0.7,
  lit: ["#7fa37a", "#5e7d5a", "#4c6649"],
  dim: ["#45583f", "#364532", "#2c3929"],
};
const CLOSED_DOOR: BlockLook = {
  height: 1.1,
  lit: ["#c98a4b", "#a06b36", "#84572b"],
  dim: ["#7a552f", "#5f4225", "#4d361e"],
};

export function draw(
  context: CanvasRenderingContext2D,
  projection: Projection,
  size: { width: number; height: number },
  scene: Scene,
): void {
  context.fillStyle = BACKGROUND;
  context.fillRect(0, 0, size.width, size.height);
  context.lineJoin = "round";
  context.textAlign = "center";
  context.textBaseline = "middle";

  const { map } = scene;
  const lit = new Set(scene.visible.map(([x, y]) => y * map.width + x));
  const openDoors = new Set(
    scene.doors
      .filter((door) => door.open)
      .map(({ tile: [x, y] }) => y * map.width + x),
  );

  drawFloor(context, projection, map, lit, openDoors);
  for (const tint of scene.tints) drawTint(context, projection, tint);

  // By diagonals, which is from back to front.
  for (let depth = 0; depth < map.width + map.height - 1; depth++) {
    const last = Math.min(depth, map.width - 1);
    for (let x = Math.max(0, depth - map.height + 1); x <= last; x++) {
      const y = depth - x;
      const index = y * map.width + x;
      const look = blockAt(map.rows[y][x], openDoors.has(index));
      if (look) drawBlock(context, projection, [x, y], look, lit.has(index));
    }
    for (const pawn of scene.pawns) {
      if (Math.round(pawn.at[0] + pawn.at[1]) === depth) {
        drawPawn(context, projection, pawn, scene.squad);
      }
    }
  }

  for (const body of scene.bodies) drawBody(context, projection, body);
  for (const trail of scene.trails) drawTrail(context, projection, trail);
  for (const way of scene.ways) drawWay(context, projection, way);
  for (const ghost of scene.ghosts) {
    drawGhost(context, projection, ghost, scene.squad);
  }

  // Once more, faintly: this changes nothing but where a block hides a character.
  context.globalAlpha = 0.5;
  for (const pawn of scene.pawns) {
    drawPawn(context, projection, pawn, scene.squad);
  }
  context.globalAlpha = 1;

  if (scene.hover) outline(context, projection, scene.hover, "#ffffff", 2);
  if (scene.spot) outline(context, projection, scene.spot, "#ffe14d", 4);
  for (const pawn of scene.pawns) {
    drawPawnLabel(context, projection, pawn, scene.maxHealth);
  }
  drawShots(context, projection, scene.shots);
  drawMarks(context, projection, scene.marks);
}

function blockAt(char: string, doorOpen: boolean): BlockLook | null {
  switch (char) {
    case "#":
      return WALL;
    case "o":
      return COVER;
    case "+":
      return doorOpen ? null : CLOSED_DOOR;
    default:
      return null;
  }
}

function drawFloor(
  context: CanvasRenderingContext2D,
  projection: Projection,
  map: GameMap,
  lit: Set<number>,
  openDoors: Set<number>,
): void {
  context.strokeStyle = BACKGROUND;
  context.lineWidth = 1;
  for (let y = 0; y < map.height; y++) {
    for (let x = 0; x < map.width; x++) {
      const index = y * map.width + x;
      const isLit = lit.has(index);
      if (openDoors.has(index))
        context.fillStyle = isLit ? "#8a6238" : "#553e26";
      else context.fillStyle = isLit ? "#59606c" : "#2b2f37";
      traceTile(context, projection, [x, y]);
      context.fill();
      context.stroke();
    }
  }
}

function traceTile(
  context: CanvasRenderingContext2D,
  projection: Projection,
  [x, y]: Tile,
): void {
  trace(context, [
    projection.corner(x, y),
    projection.corner(x + 1, y),
    projection.corner(x + 1, y + 1),
    projection.corner(x, y + 1),
  ]);
}

function trace(context: CanvasRenderingContext2D, points: Point[]): void {
  context.beginPath();
  for (const { x, y } of points) context.lineTo(x, y);
  context.closePath();
}

function drawTint(
  context: CanvasRenderingContext2D,
  projection: Projection,
  tint: Tint,
): void {
  context.globalAlpha = tint.alpha;
  context.fillStyle = tint.color;
  for (const tile of tint.tiles) {
    traceTile(context, projection, tile);
    context.fill();
  }
  context.globalAlpha = 1;
}

function drawBlock(
  context: CanvasRenderingContext2D,
  projection: Projection,
  [x, y]: Tile,
  look: BlockLook,
  isLit: boolean,
): void {
  const rise = look.height * projection.halfHeight;
  const raised = ({ x, y }: Point): Point => ({ x, y: y - rise });
  const back = projection.corner(x, y);
  const right = projection.corner(x + 1, y);
  const front = projection.corner(x + 1, y + 1);
  const left = projection.corner(x, y + 1);
  const [topColor, leftColor, rightColor] = isLit ? look.lit : look.dim;

  context.fillStyle = leftColor;
  trace(context, [left, front, raised(front), raised(left)]);
  context.fill();
  context.fillStyle = rightColor;
  trace(context, [front, right, raised(right), raised(front)]);
  context.fill();
  context.fillStyle = topColor;
  trace(context, [raised(back), raised(right), raised(front), raised(left)]);
  context.fill();
}

/** The middle of the shape of a character who stands at a tile. */
function chest(projection: Projection, tile: Tile): Point {
  const { x, y } = projection.center(tile);
  return { x, y: y - projection.halfHeight * 0.7 };
}

/** One's own squad are circles, the other squad squares, and hostiles triangles. */
function traceShape(
  context: CanvasRenderingContext2D,
  projection: Projection,
  tile: Tile,
  side: Side,
  squad: Side,
): void {
  const { x, y } = chest(projection, tile);
  const radius = projection.halfHeight * 0.95;
  if (side === squad) {
    context.beginPath();
    context.arc(x, y, radius, 0, 2 * Math.PI);
  } else if (side === "hostile") {
    trace(context, [
      { x, y: y - radius * 1.15 },
      { x: x + radius * 1.1, y: y + radius * 0.85 },
      { x: x - radius * 1.1, y: y + radius * 0.85 },
    ]);
  } else {
    context.beginPath();
    context.rect(
      x - radius * 0.9,
      y - radius * 0.9,
      radius * 1.8,
      radius * 1.8,
    );
  }
}

function drawPawn(
  context: CanvasRenderingContext2D,
  projection: Projection,
  pawn: Pawn,
  squad: Side,
): void {
  traceShape(context, projection, pawn.at, pawn.side, squad);
  context.fillStyle = SIDE_COLORS[pawn.side];
  context.fill();
  context.strokeStyle = pawn.you ? "#ffffff" : "#000000";
  context.lineWidth = pawn.you ? 3 : 1.5;
  context.stroke();
}

function drawPawnLabel(
  context: CanvasRenderingContext2D,
  projection: Projection,
  pawn: Pawn,
  maxHealth: number,
): void {
  const { x, y } = chest(projection, pawn.at);
  const top = y - projection.halfHeight * 1.2;
  const width = 28;
  context.fillStyle = "#000000";
  context.fillRect(x - width / 2 - 1, top - 5, width + 2, 5);
  context.fillStyle = "#6fdc6f";
  const filled = (width * pawn.health) / maxHealth;
  context.fillRect(x - width / 2, top - 4, filled, 3);
  write(context, pawn.label, { x, y: top - 12 }, "#ffffff");
}

function drawGhost(
  context: CanvasRenderingContext2D,
  projection: Projection,
  ghost: Ghost & { label: string },
  squad: Side,
): void {
  context.globalAlpha = 0.55;
  context.setLineDash([3, 3]);
  traceShape(context, projection, ghost.tile, ghost.side, squad);
  context.strokeStyle = SIDE_COLORS[ghost.side];
  context.lineWidth = 2;
  context.stroke();
  context.setLineDash([]);
  const { x, y } = chest(projection, ghost.tile);
  const text = `${ghost.label}, turn ${ghost.turn}`;
  write(context, text, { x, y: y - projection.halfHeight - 8 }, "#dddddd");
  context.globalAlpha = 1;
}

function drawBody(
  context: CanvasRenderingContext2D,
  projection: Projection,
  body: Body & { label: string },
): void {
  const { x, y } = projection.center(body.tile);
  const dx = projection.halfWidth * 0.45;
  const dy = projection.halfHeight * 0.45;
  context.strokeStyle = SIDE_COLORS[body.side];
  context.lineWidth = 3;
  context.beginPath();
  context.moveTo(x - dx, y - dy);
  context.lineTo(x + dx, y + dy);
  context.moveTo(x + dx, y - dy);
  context.lineTo(x - dx, y + dy);
  context.stroke();
  write(context, body.label, { x, y: y + projection.halfHeight }, "#999999");
}

function drawTrail(
  context: CanvasRenderingContext2D,
  projection: Projection,
  trail: { side: Side; pieces: Tile[][] },
): void {
  context.globalAlpha = 0.7;
  context.strokeStyle = SIDE_COLORS[trail.side];
  context.fillStyle = SIDE_COLORS[trail.side];
  context.lineWidth = 2;
  for (const piece of trail.pieces) line(context, projection, piece, 2.5);
  context.globalAlpha = 1;
}

/** A line through the middles of tiles, with a dot on each of them. */
function line(
  context: CanvasRenderingContext2D,
  projection: Projection,
  tiles: Tile[],
  dot: number,
): void {
  const points = tiles.map((tile) => projection.center(tile));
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
  projection: Projection,
  way: Way,
): void {
  if (way.steps.length === 0) return;
  context.globalAlpha = way.strong ? 1 : 0.6;
  context.strokeStyle = way.color;
  context.fillStyle = way.color;
  context.lineWidth = way.strong ? 3 : 2;
  line(context, projection, way.tiles, 2);

  // A way may come back to a tile, which then has several numbers.
  const numbers = new Map<string, { tile: Tile; steps: number[] }>();
  way.steps.forEach((step, index) => {
    const tile = way.tiles[index + 1];
    const entry = numbers.get(tile.join());
    if (entry) entry.steps.push(step);
    else numbers.set(tile.join(), { tile, steps: [step] });
  });
  for (const { tile, steps } of numbers.values()) {
    write(context, steps.join(","), projection.center(tile), way.color);
  }
  context.globalAlpha = 1;
}

function outline(
  context: CanvasRenderingContext2D,
  projection: Projection,
  tile: Tile,
  color: string,
  width: number,
): void {
  traceTile(context, projection, tile);
  context.strokeStyle = color;
  context.lineWidth = width;
  context.stroke();
}

function drawShots(
  context: CanvasRenderingContext2D,
  projection: Projection,
  shots: Shot[],
): void {
  const marks: Mark[] = [];
  for (const shot of shots) {
    const color = shot.hit ? "#ff5c5c" : "#f2f2f2";
    context.strokeStyle = color;
    context.lineWidth = shot.hit ? 3 : 1.5;
    if (shot.from && shot.to) {
      const from = chest(projection, shot.from);
      const to = chest(projection, shot.to);
      context.setLineDash(shot.hit ? [] : [6, 4]);
      context.beginPath();
      context.moveTo(from.x, from.y);
      context.lineTo(to.x, to.y);
      context.stroke();
      context.setLineDash([]);
    }
    // An end that was not seen is not hinted at, so the seen one has no direction.
    if (shot.from) star(context, projection, shot.from, "#ffe14d");
    if (shot.to) {
      star(context, projection, shot.to, color);
      const chance = shot.pct === null ? "" : ` (${shot.pct}%)`;
      const text = (shot.hit ? "HIT" : "miss") + chance;
      marks.push({ tile: shot.to, text, color });
    } else if (shot.from) {
      marks.push({ tile: shot.from, text: "fires", color: "#ffe14d" });
    }
  }
  drawMarks(context, projection, marks);
}

function star(
  context: CanvasRenderingContext2D,
  projection: Projection,
  tile: Tile,
  color: string,
): void {
  const { x, y } = chest(projection, tile);
  const reach = projection.halfHeight * 0.9;
  context.strokeStyle = color;
  context.lineWidth = 2;
  context.beginPath();
  for (let spoke = 0; spoke < 4; spoke++) {
    const angle = (spoke * Math.PI) / 4;
    const dx = Math.cos(angle) * reach;
    const dy = Math.sin(angle) * reach;
    context.moveTo(x - dx, y - dy);
    context.lineTo(x + dx, y + dy);
  }
  context.stroke();
}

/** Texts below their tiles, one under the other where a tile has several. */
function drawMarks(
  context: CanvasRenderingContext2D,
  projection: Projection,
  marks: Mark[],
): void {
  const counts = new Map<string, number>();
  for (const { tile, text, color } of marks) {
    const count = counts.get(tile.join()) ?? 0;
    counts.set(tile.join(), count + 1);
    const { x, y } = projection.center(tile);
    write(
      context,
      text,
      { x, y: y + projection.halfHeight + 4 + 13 * count },
      color,
    );
  }
}

function write(
  context: CanvasRenderingContext2D,
  text: string,
  { x, y }: Point,
  color: string,
): void {
  context.font = "bold 11px system-ui, sans-serif";
  context.strokeStyle = "#000000";
  context.lineWidth = 3;
  context.strokeText(text, x, y);
  context.fillStyle = color;
  context.fillText(text, x, y);
}
