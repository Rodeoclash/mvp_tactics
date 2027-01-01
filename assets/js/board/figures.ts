import {
  type AnimationAction,
  type AnimationClip,
  AnimationMixer,
  Box3,
  type BufferGeometry,
  CircleGeometry,
  Color,
  Group,
  type Material,
  Mesh,
  MeshBasicMaterial,
  MeshLambertMaterial,
  Object3D,
  RingGeometry,
  Vector3,
} from "three";
import { type GLTF, GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { clone } from "three/addons/utils/SkeletonUtils.js";
import { blend } from "./poses";
import {
  type Clip,
  FIGURE_HEIGHT,
  type Pose,
  type Scene,
  SIDE_COLORS,
} from "./scene";
import { headingOf } from "./tracks";
import type { GunId, Tile } from "./wire";

const BODY_URL = "/models/trooper.glb";
const GUN_URL = "/models/gun.glb";
/** The materials of both that take the colour of a side. */
const TINTED = ["Swat", "Main"];
/** The one that glows in it. */
const GLOWING = "Visor";
/** The others are nearly black, and would be one dark spot from above. */
const LIGHTER = 2;
/** The bone that holds the gun, and how the gun lies in it, in the units of the bone. */
const HAND = "WristR";
const GUN_SCALE = 0.0032;
const GUN_GRIP = 0.0012;
/** There is one model for all guns: how long, how high, and how thick each of them is. */
const GUN_SHAPES: Record<GunId, [number, number, number]> = {
  shotgun: [1.15, 1.35, 1.9],
  smg: [0.9, 1, 1],
  rifle: [1.75, 0.95, 0.9],
};

const GHOST = 0.6;
/** How much a figure glows that stands where its plan puts it. */
const GLOW = 0.45;
const DEAD = 0.65;
const HURT = new Color("#ff3b30");
const WHITE = new Color("#ffffff");

const RESTING: Pose = { clip: "Idle_Gun", part: 0, weight: 1 };
const LYING: Pose = { clip: "Death", part: 1, weight: 1 };

// Flat on the ground. The front of the model is towards +z, and so is that of the pointer.
const RING = new RingGeometry(0.4, 0.46, 32).rotateX(-Math.PI / 2);
const POINTER = new CircleGeometry(0.17, 3)
  .rotateZ(-Math.PI / 2)
  .rotateX(-Math.PI / 2)
  .translate(0, 0, 0.47);

type Flat = Mesh<BufferGeometry, MeshBasicMaterial>;

interface Look {
  at: Tile;
  /** Null if nobody knows. It stays as it was then. */
  heading: number | null;
  /** Of the body, away from the heading. */
  twist: number;
  poses: Pose[];
  color: string;
  alpha: number;
  flash: number;
  glow: number;
  /** Null if nobody knows, as with the heading. */
  gun: GunId | null;
  /** Of the ring around the feet. */
  ring: string | null;
  /** Nobody who is dead points anywhere. */
  pointer: boolean;
}

interface Model {
  body: GLTF;
  gun: GLTF;
  scale: number;
  /** The end of the barrel, in the units of the gun. */
  muzzle: Vector3;
}

/** The characters, all made from one model. */
export class Figures {
  readonly group = new Group();
  private model: Model | null = null;
  private readonly figures = new Map<string, Figure>();

  constructor(onLoaded: () => void) {
    void this.load().then(onLoaded);
  }

  show(scene: Scene): void {
    if (!this.model) return;
    const looks = looksOf(scene);
    for (const [key, figure] of this.figures) {
      if (!looks.has(key)) {
        figure.remove();
        this.figures.delete(key);
      }
    }
    for (const [key, look] of looks) {
      let figure = this.figures.get(key);
      if (!figure) {
        figure = new Figure(this.model, look.color);
        this.figures.set(key, figure);
        this.group.add(figure.root);
      }
      figure.show(look);
    }
  }

  /** Where the shots of somebody leave the gun. */
  muzzleOf(id: number): Vector3 | null {
    const figure = this.figures.get(characterKey(id));
    return figure?.muzzle.getWorldPosition(new Vector3()) ?? null;
  }

  private async load(): Promise<void> {
    const loader = new GLTFLoader();
    const [body, gun] = await Promise.all([
      loader.loadAsync(BODY_URL),
      loader.loadAsync(GUN_URL),
    ]);
    const size = new Box3().setFromObject(body.scene).getSize(new Vector3());
    const { max } = new Box3().setFromObject(gun.scene);
    this.model = {
      body,
      gun,
      scale: FIGURE_HEIGHT / size.y,
      muzzle: new Vector3(max.x, 0.7 * max.y, 0),
    };
  }
}

/** The same while somebody lives and when they are dead, so that they fall where they stood. */
function characterKey(id: number): string {
  return `character ${id}`;
}

function looksOf(scene: Scene): Map<string, Look> {
  const looks = new Map<string, Look>();
  const still = {
    twist: 0,
    poses: [RESTING],
    flash: 0,
    glow: 0,
    pointer: true,
  };

  for (const pawn of scene.pawns) {
    const { id, side, at, facing, gun, you, motion, aim, really } = pawn;
    const heading = headingOf(facing);
    const poses = [{ ...RESTING }];
    blend(poses, "Idle_Gun_Pointing", 0, aim.weight);
    looks.set(characterKey(id), {
      ...still,
      at,
      heading,
      color: SIDE_COLORS[side],
      alpha: 1,
      glow: really ? GLOW : 0,
      gun,
      ring: you ? "#ffffff" : null,
      poses,
      twist: aim.twist,
      ...motion,
    });
  }
  for (const { id, side, tile, facing, gun } of scene.ghosts) {
    const color = SIDE_COLORS[side];
    const heading = headingOf(facing);
    const look = { at: tile, heading, color, alpha: GHOST, gun, ring: color };
    looks.set(`ghost ${id}`, { ...still, ...look });
  }
  for (const { id, side, tile, fall } of scene.bodies) {
    const part = fall?.part ?? 1;
    looks.set(characterKey(id), {
      ...still,
      at: fall?.at ?? tile,
      heading: fall?.heading ?? null,
      poses: [{ ...LYING, part }],
      color: SIDE_COLORS[side],
      alpha: 1 - (1 - DEAD) * part,
      flash: fall?.flash ?? 0,
      gun: fall?.gun ?? null,
      ring: null,
      pointer: false,
    });
  }
  return looks;
}

class Figure {
  readonly root = new Group();
  readonly muzzle = new Object3D();
  private readonly body: Object3D;
  private readonly held: Object3D;
  private readonly mixer: AnimationMixer;
  private readonly clips: AnimationClip[];
  private readonly actions = new Map<Clip, AnimationAction>();
  private readonly materials: Material[] = [];
  private readonly ring: Flat;
  private readonly pointer: Flat;
  private posed = "";

  constructor({ body, gun, scale, muzzle }: Model, color: string) {
    this.body = clone(body.scene);
    this.body.scale.setScalar(scale);
    this.held = this.addGun(gun, muzzle);
    this.body.traverse((part) => this.paint(part, color));
    this.mixer = new AnimationMixer(this.body);
    this.clips = body.animations;
    this.ring = this.flat(RING, color);
    this.pointer = this.flat(POINTER, color);
    // Somebody who faces away would hide it.
    this.pointer.material.depthTest = false;
    this.pointer.renderOrder = 1;
    this.root.add(this.body, this.ring, this.pointer);
  }

  show(look: Look): void {
    const { at, heading, twist, poses, alpha, flash, glow, ring, pointer } =
      look;
    this.root.position.set(at[0] + 0.5, 0, at[1] + 0.5);
    if (heading !== null) this.root.rotation.y = heading;
    this.body.rotation.y = twist;
    if (look.gun) {
      this.held.scale.set(...GUN_SHAPES[look.gun]).multiplyScalar(GUN_SCALE);
    }

    this.ring.visible = ring !== null;
    this.pointer.visible = pointer;
    this.ring.material.color.set(ring ?? look.color);
    this.pointer.material.color.set(ring ?? look.color);

    const clear = alpha < 1;
    for (const material of this.materials) {
      // Three.js draws the two kinds with different programs.
      if (material.transparent !== clear) material.needsUpdate = true;
      material.transparent = clear;
      material.opacity = alpha;
      if (material instanceof MeshLambertMaterial) {
        material.emissive
          .set(look.color)
          .lerp(WHITE, 0.3)
          .multiplyScalar(glow)
          .lerp(HURT, flash);
      }
    }
    this.pose(poses);
  }

  remove(): void {
    this.root.removeFromParent();
    this.mixer.uncacheRoot(this.body);
    for (const material of this.materials) material.dispose();
  }

  private pose(poses: Pose[]): void {
    const pose = JSON.stringify(poses);
    if (pose === this.posed) return;
    this.posed = pose;
    for (const action of this.actions.values()) action.setEffectiveWeight(0);
    for (const { clip, part, weight } of poses) {
      const action = this.action(clip);
      action.setEffectiveWeight(weight);
      // Not the very end, which is the beginning of the next round.
      action.time = Math.min(part, 0.999) * action.getClip().duration;
    }
    this.mixer.update(0);
  }

  private action(name: Clip): AnimationAction {
    const known = this.actions.get(name);
    if (known) return known;
    const clip = this.clips.find((other) => other.name.endsWith(`|${name}`));
    if (!clip) throw new Error(`the model has no animation ${name}`);
    const action = this.mixer.clipAction(clip).play();
    this.actions.set(name, action);
    return action;
  }

  private addGun(gun: GLTF, muzzle: Vector3): Object3D {
    const hand = this.body.getObjectByName(HAND);
    if (!hand) throw new Error(`the model has no bone ${HAND}`);
    const held = gun.scene.clone();
    held.position.y = GUN_GRIP;
    // The barrel goes along the hand.
    held.rotation.z = Math.PI / 2;
    this.muzzle.position.copy(muzzle);
    held.add(this.muzzle);
    hand.add(held);
    return held;
  }

  private paint(part: Object3D, side: string): void {
    if (!(part instanceof Mesh)) return;
    const { name, color: own } = part.material as MeshLambertMaterial;
    const material =
      name === GLOWING
        ? new MeshBasicMaterial({ color: new Color(side).lerp(WHITE, 0.4) })
        : new MeshLambertMaterial({
            color: TINTED.includes(name)
              ? side
              : own.clone().multiplyScalar(LIGHTER),
          });
    this.materials.push(material);
    part.material = material;
    // The bounds are those of the pose that the model was made in.
    part.frustumCulled = false;
  }

  private flat(geometry: BufferGeometry, color: string): Flat {
    const flat = new Mesh(geometry, new MeshBasicMaterial({ color }));
    this.materials.push(flat.material);
    flat.position.y = 0.03;
    return flat;
  }
}
