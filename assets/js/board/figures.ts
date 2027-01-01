import {
  type AnimationClip,
  AnimationMixer,
  Box3,
  CircleGeometry,
  Group,
  type Material,
  Mesh,
  MeshBasicMaterial,
  MeshLambertMaterial,
  type Object3D,
  RingGeometry,
  Vector3,
} from "three";
import { type GLTF, GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { clone } from "three/addons/utils/SkeletonUtils.js";
import { FIGURE_HEIGHT, type Scene, SIDE_COLORS } from "./scene";
import type { Direction, Tile } from "./wire";

const MODEL_URL = "/models/robot.glb";
/** The part of the model that takes the colour of a side. */
const TINTED = "Main";
/** Seconds of the walk for each tile. */
const STRIDE = 0.48;
const CLEAR = 0.35;

// Flat on the ground. The front of the model is towards +z, and so is that of the pointer.
const RING = new RingGeometry(0.4, 0.46, 32).rotateX(-Math.PI / 2);
const POINTER = new CircleGeometry(0.17, 3)
  .rotateZ(-Math.PI / 2)
  .rotateX(-Math.PI / 2)
  .translate(0, 0, 0.47);

interface Look {
  at: Tile;
  facing: Direction;
  color: string;
  clear: boolean;
  /** Of the ring around the feet. */
  ring: string | null;
  clip: "Idle" | "Walking" | "Death";
  /** How far into the clip. Of the death only the end is shown. */
  seconds: number;
}

/** The characters, all made from one model. */
export class Figures {
  readonly group = new Group();
  private model: { gltf: GLTF; scale: number } | null = null;
  private readonly figures = new Map<string, Figure>();

  constructor(onLoaded: () => void) {
    void new GLTFLoader().loadAsync(MODEL_URL).then((gltf) => {
      const size = new Box3().setFromObject(gltf.scene).getSize(new Vector3());
      this.model = { gltf, scale: FIGURE_HEIGHT / size.y };
      onLoaded();
    });
  }

  show(scene: Scene): void {
    if (!this.model) return;
    const { gltf, scale } = this.model;
    const looks = looksOf(scene);
    for (const [key, figure] of this.figures) {
      if (!looks.has(key)) {
        this.group.remove(figure.root);
        this.figures.delete(key);
      }
    }
    for (const [key, look] of looks) {
      let figure = this.figures.get(key);
      if (!figure) {
        figure = new Figure(gltf, scale, look);
        this.figures.set(key, figure);
        this.group.add(figure.root);
      }
      figure.show(look);
    }
  }
}

/** By a key that stays the same as long as the colours do. */
function looksOf(scene: Scene): Map<string, Look> {
  const looks = new Map<string, Look>();
  const standing = { clip: "Idle", seconds: 0 } as const;
  for (const { id, side, at, facing, you, walked } of scene.pawns) {
    looks.set(`pawn ${id}`, {
      at,
      facing,
      color: SIDE_COLORS[side],
      clear: false,
      ring: you ? "#ffffff" : null,
      ...(walked === null
        ? standing
        : { clip: "Walking", seconds: walked * STRIDE }),
    });
  }
  for (const { id, side, tile, facing } of scene.ghosts) {
    const color = SIDE_COLORS[side];
    const look = { at: tile, facing, color, clear: true, ring: color };
    looks.set(`ghost ${id}`, { ...look, ...standing });
  }
  for (const { id, tile, facing, color, moved } of scene.stands) {
    if (!moved) continue;
    const look = { at: tile, facing, color, clear: true, ring: null };
    looks.set(`stand ${id}`, { ...look, ...standing });
  }
  for (const { id, side, tile } of scene.bodies) {
    looks.set(`body ${id}`, {
      at: tile,
      // Nobody is told which way it lies.
      facing: [0, 1],
      color: SIDE_COLORS[side],
      clear: true,
      ring: null,
      clip: "Death",
      seconds: 0,
    });
  }
  return looks;
}

class Figure {
  readonly root = new Group();
  private readonly mixer: AnimationMixer;
  private readonly clips: AnimationClip[];
  private posed = "";

  constructor(gltf: GLTF, scale: number, look: Look) {
    const body = clone(gltf.scene);
    body.scale.setScalar(scale);
    body.traverse((part) => paint(part, look));
    this.mixer = new AnimationMixer(body);
    this.clips = gltf.animations;
    this.root.add(body);

    if (look.clip !== "Death") this.addFlat(POINTER, look.ring ?? look.color);
    if (look.ring) this.addFlat(RING, look.ring);
  }

  show({ at, facing, clip, seconds }: Look): void {
    this.root.position.set(at[0] + 0.5, 0, at[1] + 0.5);
    this.root.rotation.y = Math.atan2(facing[0], facing[1]);

    const pose = `${clip} ${seconds}`;
    if (pose === this.posed) return;
    this.posed = pose;
    const found = this.clips.find(({ name }) => name === clip);
    if (!found) throw new Error(`the model has no animation ${clip}`);
    this.mixer.stopAllAction();
    this.mixer.clipAction(found).play();
    // Not the very end, which is the beginning of the next round.
    const end = found.duration - 0.01;
    this.mixer.setTime(clip === "Death" ? end : seconds);
  }

  private addFlat(geometry: RingGeometry | CircleGeometry, color: string) {
    const material = new MeshBasicMaterial({ color });
    // Somebody who faces away would hide the pointer.
    material.depthTest = geometry !== POINTER;
    const flat = new Mesh(geometry, material);
    flat.renderOrder = geometry === POINTER ? 1 : 0;
    flat.position.y = 0.03;
    this.root.add(flat);
  }
}

function paint(part: Object3D, { color, clear }: Look): void {
  if (!(part instanceof Mesh)) return;
  const { name, color: own } = part.material as Material & {
    color: MeshLambertMaterial["color"];
  };
  part.material = new MeshLambertMaterial({
    color: name === TINTED ? color : own,
    transparent: clear,
    opacity: clear ? CLEAR : 1,
  });
  // The bounds are those of the pose that the model was made in.
  part.frustumCulled = false;
}
