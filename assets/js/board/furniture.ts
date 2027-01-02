import {
  Box3,
  BoxGeometry,
  type BufferGeometry,
  Color,
  Float32BufferAttribute,
  type Group,
  Mesh,
  MeshBasicMaterial,
  Vector3,
} from "three";
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { mergeGeometries } from "three/addons/utils/BufferGeometryUtils.js";
import type { GameMap, TileType } from "./wire";

/** To the right, down, to the left, and up: a quarter turn each. */
const SIDES = [
  [1, 0],
  [0, 1],
  [-1, 0],
  [0, -1],
] as const;

/**
 * Something that can stand on a tile, as a box of size 1 around the origin would, and how far it
 * is turned around the axis that points up.
 */
export interface Piece {
  shape: BufferGeometry;
  turn: number;
}

/**
 * Of a model, whose front is towards +z. All are stretched to `size` around `at`, in a box of
 * size 1 around the origin that is as high as the type of the object.
 */
interface Part {
  /** In `/models/office`. A plain box if left out. */
  file?: string;
  size: [number, number, number];
  at: [number, number, number];
  /** Turned right round, for a file whose front is its back here. */
  isReversed?: boolean;
  /**
   * What does not have the colour of the type: all of the part, or what has some materials of
   * the file, by their names.
   */
  colour?: string | Record<string, string>;
}

const DARK = "#1b1d22";
const AMBER = "#e39a1f";

/** Of the models that are not just one file of their name. */
const MODELS: Record<string, Part[]> = {
  desk_computer: [
    { file: "desk", size: [1, 1, 1], at: [0, 0, 0] },
    {
      file: "screen",
      isReversed: true,
      size: [0.56, 0.62, 0.18],
      at: [0, 0.81, -0.16],
      colour: { metalDark: DARK, metal: "#c3cbc9" },
    },
    { size: [0.42, 0.04, 0.14], at: [0, 0.52, 0.16], colour: DARK },
  ],
  plant: [
    {
      file: "plant",
      size: [0.96, 1.5, 0.96],
      at: [0, 0.25, 0],
      colour: { Black: "#3a3c43", Brown: DARK },
    },
  ],
  printer: [
    { size: [0.8, 0.5, 0.7], at: [0, -0.25, 0], colour: "#3a3c43" },
    { file: "printer", size: [0.76, 0.6, 0.86], at: [0, 0.3, 0] },
    { size: [0.3, 0.02, 0.2], at: [0, 0.37, 0], colour: "#dfe2e0" },
  ],
  server_rack: [
    { size: [0.94, 1, 0.8], at: [0, 0, -0.06] },
    ...Array.from(
      { length: 6 },
      (_, unit): Part => ({
        size: [0.78, 0.1, 0.1],
        at: [0, -0.38 + unit * 0.15, 0.39],
      }),
    ),
  ],
  table: [
    { size: [1, 0.16, 1], at: [0, 0.42, 0] },
    { size: [0.4, 0.84, 0.4], at: [0, -0.08, 0], colour: DARK },
  ],
  whiteboard: [
    { size: [1, 0.62, 0.08], at: [0, 0.16, 0], colour: DARK },
    { size: [0.94, 0.54, 0.04], at: [0, 0.16, 0.04] },
    { size: [0.9, 0.03, 0.1], at: [0, -0.16, 0.08], colour: AMBER },
    { size: [0.06, 0.4, 0.06], at: [-0.4, -0.3, 0], colour: DARK },
    { size: [0.06, 0.4, 0.06], at: [0.4, -0.3, 0], colour: DARK },
    { size: [0.06, 0.04, 0.6], at: [-0.4, -0.48, 0], colour: DARK },
    { size: [0.06, 0.04, 0.6], at: [0.4, -0.48, 0], colour: DARK },
  ],
};

export const PLAIN: Piece = {
  shape: painted(new BoxGeometry(), [1, 1, 1]),
  turn: 0,
};

/** Shapes for the types of a map that have a model. */
export class Furniture {
  /** By the name of the model. Null is one that is not there, and is drawn as a box. */
  private readonly shapes = new Map<string, BufferGeometry | null>();

  constructor(
    /** Something that was drawn as a box has its model now. */
    private readonly onLoaded: () => void,
  ) {}

  /** Makes the models of a map that were not asked for before. */
  load(map: GameMap): void {
    const loads = Object.values(map.types).flatMap(
      ({ model, breaks, colour }) => {
        if (model === null || breaks || this.shapes.has(model)) return [];
        this.shapes.set(model, null);
        return [
          shapeOf(model, new Color(colour)).then((shape) => {
            this.shapes.set(model, shape);
          }),
        ];
      },
    );
    if (loads.length === 0) return;
    // The boxes stay for those that did not come.
    void Promise.allSettled(loads).then(this.onLoaded);
  }

  pieceOf(map: GameMap, x: number, y: number, type: TileType): Piece {
    const shape = type.model === null ? null : this.shapes.get(type.model);
    if (!shape) return PLAIN;
    const { turn } = map.palette[map.levels[0][y][x]];
    return { shape, turn: (-turn * Math.PI) / 2 };
  }
}

/** The type of what stands on a tile of the lowest level, if anything does. */
export function blockAt(map: GameMap, x: number, y: number): TileType | null {
  const kind = map.palette[map.levels[0][y]?.[x] ?? ""];
  return kind?.object ? map.types[kind.object] : null;
}

/**
 * To which sides something thin goes on from the middle of its tile, in the order of `SIDES`:
 * to others like it, and on to what hides everything behind it, or else straight on.
 */
export function armsOf(map: GameMap, x: number, y: number): boolean[] {
  const own = blockAt(map, x, y);
  const beside = SIDES.map(([dx, dy]) => blockAt(map, x + dx, y + dy));
  const same = beside.map((type) => type !== null && type === own);
  const walls = beside.map((type) => type?.see === false);
  const count = same.filter(Boolean).length;
  if (count > 0) {
    return same.map((joins, side) => {
      const opposite = (side + 2) % 4;
      return joins || (same[opposite] && (count === 1 || walls[side]));
    });
  }
  const isBetween = walls[1] && walls[3];
  const isAcross = walls[0] && walls[2];
  const isDown = !isAcross && (isBetween || walls[1] || walls[3]);
  return [!isDown, isDown, !isDown, isDown];
}

/** All parts of a model as one geometry with flat sides. */
async function shapeOf(model: string, own: Color): Promise<BufferGeometry> {
  const parts = MODELS[model] ?? [
    { file: model, size: [1, 1, 1], at: [0, 0, 0] },
  ];
  const shapes = parts.map(async (part) => {
    const shape = part.file
      ? fileShape(await fetched(part.file), part.colour, own)
      : painted(new BoxGeometry(), tintOf(part.colour, "", own));
    if (part.isReversed) shape.rotateY(Math.PI);
    return shape.scale(...part.size).translate(...part.at);
  });
  const all = mergeGeometries(await Promise.all(shapes));
  all.computeVertexNormals();
  return all;
}

async function fetched(file: string): Promise<Group> {
  const loader = new GLTFLoader();
  // The colours are given here, so the textures of the file are not even unpacked.
  loader.register((parser) => ({
    name: "plain",
    loadMaterial: async (index) => {
      const { name } = parser.json.materials[index];
      return new MeshBasicMaterial({ name });
    },
  }));
  return (await loader.loadAsync(`/models/office/${file}.glb`)).scene;
}

/** Of a file, stretched to a box of size 1. */
function fileShape(
  scene: Group,
  colour: Part["colour"],
  own: Color,
): BufferGeometry {
  scene.updateMatrixWorld(true);
  const shapes: BufferGeometry[] = [];
  scene.traverse((mesh) => {
    if (!(mesh instanceof Mesh)) return;
    const tint = tintOf(colour, mesh.material.name, own);
    shapes.push(painted(mesh.geometry, tint).applyMatrix4(mesh.matrixWorld));
  });
  const all = mergeGeometries(shapes);
  all.computeBoundingBox();
  const box = all.boundingBox ?? new Box3();
  const middle = box.getCenter(new Vector3());
  const size = box.getSize(new Vector3());
  return all
    .translate(-middle.x, -middle.y, -middle.z)
    .scale(1 / size.x, 1 / size.y, 1 / size.z);
}

/** What the colour of a type is multiplied with to get that of a part. */
function tintOf(
  colour: Part["colour"],
  material: string,
  own: Color,
): [number, number, number] {
  const wanted = typeof colour === "object" ? colour[material] : colour;
  if (!wanted) return [1, 1, 1];
  const { r, g, b } = new Color(wanted);
  return [r / own.r, g / own.g, b / own.b];
}

/** A copy with a corner of its own for each triangle, so that its sides can be flat. */
function painted(
  geometry: BufferGeometry,
  tint: [number, number, number],
): BufferGeometry {
  const copy = geometry.index ? geometry.toNonIndexed() : geometry.clone();
  for (const name of Object.keys(copy.attributes)) {
    if (name !== "position") copy.deleteAttribute(name);
  }
  const { count } = copy.getAttribute("position");
  const colors = Array.from({ length: count }, () => tint).flat();
  copy.setAttribute("color", new Float32BufferAttribute(colors, 3));
  copy.computeVertexNormals();
  return copy;
}
