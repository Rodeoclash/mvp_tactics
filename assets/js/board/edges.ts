import type { Tile } from "./wire";

/** A side of a tile, from one corner to the next. */
export type Edge = [Tile, Tile];

const SIDES: Tile[] = [
  [1, 0],
  [-1, 0],
  [0, 1],
  [0, -1],
];

/** Every side between one of the tiles and one that is not among them. */
export function edgesOf(tiles: Tile[]): Edge[] {
  const covered = keysOf(tiles);
  return sidesTo(tiles, (key) => !covered.has(key));
}

/** The same without the edges of the holes in them. */
export function outerEdgesOf(tiles: Tile[]): Edge[] {
  if (tiles.length === 0) return [];
  const covered = keysOf(tiles);
  const columns = tiles.map(([x]) => x);
  const rows = tiles.map(([, y]) => y);
  const [left, right] = [Math.min(...columns) - 1, Math.max(...columns) + 1];
  const [top, bottom] = [Math.min(...rows) - 1, Math.max(...rows) + 1];

  // A corner of the frame around them, and all that is beside it, and so on.
  const around: Tile[] = [[left, top]];
  const outside = keysOf(around);
  for (const [x, y] of around) {
    for (const [dx, dy] of SIDES) {
      const next: Tile = [x + dx, y + dy];
      const key = next.join();
      const isInFrame =
        next[0] >= left &&
        next[0] <= right &&
        next[1] >= top &&
        next[1] <= bottom;
      if (!isInFrame || covered.has(key) || outside.has(key)) continue;
      outside.add(key);
      around.push(next);
    }
  }
  return sidesTo(tiles, (key) => outside.has(key));
}

function keysOf(tiles: Tile[]): Set<string> {
  return new Set(tiles.map((tile) => tile.join()));
}

/** The sides of the tiles beyond which is a tile that counts. */
function sidesTo(tiles: Tile[], counts: (key: string) => boolean): Edge[] {
  return tiles.flatMap(([x, y]) =>
    SIDES.filter(([dx, dy]) => counts([x + dx, y + dy].join())).map(
      ([dx, dy]): Edge => {
        const at = (end: number): Tile => [
          x + 0.5 + dx / 2 + dy * end,
          y + 0.5 + dy / 2 + dx * end,
        ];
        return [at(-0.5), at(0.5)];
      },
    ),
  );
}
