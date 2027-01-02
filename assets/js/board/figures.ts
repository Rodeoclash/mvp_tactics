import {
  type AnimationAction,
  type AnimationClip,
  AnimationMixer,
  Box3,
  type BufferGeometry,
  CircleGeometry,
  Color,
  CylinderGeometry,
  Group,
  type Material,
  Mesh,
  MeshBasicMaterial,
  MeshLambertMaterial,
  Object3D,
  RingGeometry,
  SkinnedMesh,
  Vector3,
} from "three";
import { type GLTF, GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { clone } from "three/addons/utils/SkeletonUtils.js";
import { blend } from "./poses";
import {
  type Clip,
  FIGURE_HEIGHT,
  KNOWN_COLOR,
  type Pose,
  type Scene,
  SIDE_COLORS,
} from "./scene";
import { headingOf } from "./tracks";
import type { GunId, Kind, Side, Tile } from "./wire";

const TROOPER_URL = "/models/trooper.glb";
const DRONE_URL = "/models/drone.glb";
const GUN_URL = "/models/gun.glb";
/** The materials of the trooper and the gun that take the colour of a squad. */
const TINTED = ["Swat", "Main"];
/** The one that glows in it. */
const GLOWING = "Visor";
/** The others are nearly black, and would be one dark spot from above. */
const LIGHTER = 2;
/** The materials of the drone, and of the gun where it has others. */
const DRONE_COLORS: Record<string, string> = {
  Main: "#2c313a",
  Main2: "#434a56",
  Edge: "#8a93a1",
};
const DRONE_DARK = "#14161a";
const DRONE_EYE = "#ff2e3c";
/** In tiles, from one foot to the other. */
const DRONE_WIDTH = 1.55;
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
/** In tiles. How long the gun on a drone would be at a length of 1, and how far above its shell. */
const MOUNTED = 0.7;
const MOUNT_ABOVE = 0.02;
/** How far that gun hangs down until it aims. */
const LOWERED = 0.4;

/** The bone of the head, and the band that a bot has around it. In tiles. */
const HEAD = "Head";
const BAND = new CylinderGeometry(0.105, 0.105, 0.06, 20);
const BAND_ABOVE = 0.08;
const BOT_COLOR = "#c8ff3d";

/** Of somebody who was seen a turn ago, what is left of that after each turn more, and at least. */
const GHOST = 0.6;
const FADING = 0.8;
const FAINTEST = 0.25;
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
  kind: Kind;
  side: Side;
  at: Tile;
  /** Null if nobody knows. It stays as it was then. */
  heading: number | null;
  /** Of the body, away from the heading. */
  twist: number;
  poses: Pose[];
  alpha: number;
  flash: number;
  glow: number;
  /** Null if nobody knows, as with the heading. */
  gun: GunId | null;
  /** The colours of the ring around the feet, and of the pointer to the front. */
  ring: string | null;
  pointer: string | null;
}

interface Model {
  gltf: GLTF;
  scale: number;
}

interface Models {
  trooper: Model;
  drone: Model;
  gun: {
    gltf: GLTF;
    /** The end of the barrel, in the units of the gun. */
    muzzle: Vector3;
    length: number;
  };
}

/** The characters: troopers in the colours of their squads, and drones, which are the hostiles. */
export class Figures {
  readonly group = new Group();
  private models: Models | null = null;
  private readonly figures = new Map<string, Figure>();

  constructor(onLoaded: () => void) {
    void this.load().then(onLoaded);
  }

  show(scene: Scene): void {
    if (!this.models) return;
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
        figure =
          look.side === "hostile"
            ? new Drone(this.models)
            : new Trooper(this.models, look);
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
    const [trooper, drone, gun] = await Promise.all(
      [TROOPER_URL, DRONE_URL, GUN_URL].map((url) => loader.loadAsync(url)),
    );
    const sizeOf = ({ scene }: GLTF) =>
      new Box3().setFromObject(scene).getSize(new Vector3());
    const { max } = new Box3().setFromObject(gun.scene);
    this.models = {
      trooper: { gltf: trooper, scale: FIGURE_HEIGHT / sizeOf(trooper).y },
      drone: { gltf: drone, scale: DRONE_WIDTH / sizeOf(drone).x },
      gun: {
        gltf: gun,
        muzzle: new Vector3(max.x, 0.7 * max.y, 0),
        length: sizeOf(gun).x,
      },
    };
  }
}

/** The same while somebody lives and when they are dead, so that they fall where they stood. */
function characterKey(id: number): string {
  return `character ${id}`;
}

function looksOf(scene: Scene): Map<string, Look> {
  const looks = new Map<string, Look>();
  const still = { twist: 0, poses: [RESTING], flash: 0, glow: 0 };

  for (const pawn of scene.pawns) {
    const { id, kind, side, at, facing, gun, you, motion, aim, really } = pawn;
    const poses = [{ ...RESTING }];
    blend(poses, "Idle_Gun_Pointing", 0, aim.weight);
    looks.set(characterKey(id), {
      kind,
      side,
      at,
      heading: headingOf(facing),
      alpha: 1,
      flash: 0,
      glow: really ? GLOW : 0,
      gun,
      ring: you ? "#ffffff" : null,
      pointer: you ? "#ffffff" : SIDE_COLORS[side],
      poses,
      twist: aim.twist,
      ...motion,
    });
  }
  for (const { id, kind, side, tile, facing, gun, turn } of scene.ghosts) {
    const older = Math.max(0, scene.turn - turn - 1);
    looks.set(`ghost ${id}`, {
      ...still,
      kind,
      side,
      at: tile,
      heading: headingOf(facing),
      alpha: Math.max(FAINTEST, GHOST * FADING ** older),
      gun,
      ring: KNOWN_COLOR,
      pointer: KNOWN_COLOR,
    });
  }
  for (const { id, kind, side, tile, fall } of scene.bodies) {
    const part = fall?.part ?? 1;
    looks.set(characterKey(id), {
      ...still,
      kind,
      side,
      at: fall?.at ?? tile,
      heading: fall?.heading ?? null,
      poses: [{ ...LYING, part }],
      alpha: 1 - (1 - DEAD) * part,
      flash: fall?.flash ?? 0,
      gun: fall?.gun ?? null,
      ring: null,
      pointer: null,
    });
  }
  return looks;
}

/** What stands on the board for somebody, with the marks on the ground around it. */
abstract class Figure {
  readonly root = new Group();
  readonly muzzle = new Object3D();
  protected readonly body: Object3D;
  protected readonly materials: Material[] = [];
  private readonly ring = this.flat(RING);
  private readonly pointer = this.flat(POINTER);
  private readonly mixer: AnimationMixer;
  private readonly clips: AnimationClip[];
  private readonly actions = new Map<string, AnimationAction>();
  private posed = "";

  constructor({ gltf, scale }: Model) {
    this.body = clone(gltf.scene);
    this.body.scale.setScalar(scale);
    this.mixer = new AnimationMixer(this.body);
    this.clips = gltf.animations;
    // Somebody who faces away would hide it.
    this.pointer.material.depthTest = false;
    this.pointer.renderOrder = 1;
    this.root.add(this.ring, this.pointer, this.body);
  }

  show(look: Look): void {
    const { side, at, heading, twist, alpha, flash, glow, poses } = look;
    this.root.position.set(at[0] + 0.5, 0, at[1] + 0.5);
    if (heading !== null) this.root.rotation.y = heading;
    this.body.rotation.y = twist;

    for (const [flat, color] of [
      [this.ring, look.ring],
      [this.pointer, look.pointer],
    ] as const) {
      flat.visible = color !== null;
      if (color !== null) flat.material.color.set(color);
    }

    const clear = alpha < 1;
    for (const material of this.materials) {
      // Three.js draws the two kinds with different programs.
      if (material.transparent !== clear) material.needsUpdate = true;
      material.transparent = clear;
      material.opacity = alpha;
      if (material instanceof MeshLambertMaterial) {
        material.emissive
          .set(SIDE_COLORS[side])
          .lerp(WHITE, 0.3)
          .multiplyScalar(glow)
          .lerp(HURT, flash);
      }
    }
    this.hold(look);

    const pose = JSON.stringify(poses);
    if (pose === this.posed) return;
    this.posed = pose;
    this.pose(poses);
  }

  remove(): void {
    this.root.removeFromParent();
    for (const material of this.materials) material.dispose();
    this.mixer.uncacheRoot(this.body);
    // Each has a texture of its own on the graphics card.
    this.body.traverse((part) => {
      if (part instanceof SkinnedMesh) part.skeleton.dispose();
    });
  }

  /** The gun. */
  protected abstract hold(look: Look): void;

  /** What the model calls a clip, or the one that it has instead. */
  protected abstract nameOf(clip: Clip): string;

  protected abstract materialOf(own: MeshLambertMaterial): Material;

  protected paint(): void {
    this.body.traverse((part) => {
      if (!(part instanceof Mesh)) return;
      const material = this.materialOf(part.material);
      this.materials.push(material);
      part.material = material;
      // The bounds are those of the pose that the model was made in.
      part.frustumCulled = false;
    });
  }

  protected bone(name: string): Object3D {
    const bone = this.body.getObjectByName(name);
    if (!bone) throw new Error(`the model has no bone ${name}`);
    return bone;
  }

  private pose(poses: Pose[]): void {
    for (const action of this.actions.values()) action.setEffectiveWeight(0);
    for (const { clip, part, weight } of poses) {
      const action = this.action(this.nameOf(clip));
      // Two of them can be the same clip of the model.
      const before = action.getEffectiveWeight();
      action.setEffectiveWeight(before + weight);
      if (before > weight) continue;
      // Not the very end, which is the beginning of the next round.
      action.time = Math.min(part, 0.999) * action.getClip().duration;
    }
    this.mixer.update(0);
  }

  private action(name: string): AnimationAction {
    const known = this.actions.get(name);
    if (known) return known;
    const clip = this.clips.find((other) => other.name.endsWith(`|${name}`));
    if (!clip) throw new Error(`the model has no animation ${name}`);
    const action = this.mixer.clipAction(clip).play();
    action.setEffectiveWeight(0);
    this.actions.set(name, action);
    return action;
  }

  private flat(geometry: BufferGeometry): Flat {
    const flat = new Mesh(geometry, new MeshBasicMaterial());
    this.materials.push(flat.material);
    flat.position.y = 0.03;
    return flat;
  }
}

/** A member of a squad. */
class Trooper extends Figure {
  private readonly held: Object3D;
  private readonly color: string;

  constructor({ trooper, gun }: Models, { side, kind }: Look) {
    super(trooper);
    this.color = SIDE_COLORS[side];
    this.held = this.addGun(gun);
    this.paint();
    if (kind === "bot") this.addBand();
  }

  protected hold({ gun }: Look): void {
    if (!gun) return;
    this.held.scale.set(...GUN_SHAPES[gun]).multiplyScalar(GUN_SCALE);
    this.held.visible = true;
  }

  protected nameOf(clip: Clip): string {
    return clip;
  }

  protected materialOf({ name, color }: MeshLambertMaterial): Material {
    if (name === GLOWING) {
      return new MeshBasicMaterial({
        color: new Color(this.color).lerp(WHITE, 0.4),
      });
    }
    return new MeshLambertMaterial({
      color: TINTED.includes(name)
        ? this.color
        : color.clone().multiplyScalar(LIGHTER),
    });
  }

  private addGun({ gltf, muzzle }: Models["gun"]): Object3D {
    const held = gltf.scene.clone();
    // Nobody knows what somebody carried who was dead when the squad came by. In the units of
    // the hand, the model is as big as half the board until it has the size of a gun.
    held.visible = false;
    held.position.y = GUN_GRIP;
    // The barrel goes along the hand.
    held.rotation.z = Math.PI / 2;
    this.muzzle.position.copy(muzzle);
    held.add(this.muzzle);
    this.bone(HAND).add(held);
    return held;
  }

  /** Around the helmet, where it is seen from above. */
  private addBand(): void {
    const material = new MeshBasicMaterial({ color: BOT_COLOR });
    this.materials.push(material);
    const band = new Mesh(BAND, material);
    const head = this.bone(HEAD);
    head.getWorldPosition(band.position);
    band.position.y += BAND_ABOVE;
    // Keeps its place and its size, whatever those of the bone are.
    head.attach(band);
  }
}

/** The model has no clip for these. Its gun moves by itself, and a hit is a flash. */
const DRONE_CLIPS: Record<Clip, string> = {
  Idle_Gun: "Idle",
  Idle_Gun_Pointing: "Idle",
  Idle_Gun_Shoot: "Shoot",
  HitRecieve: "Idle",
  Interact: "Idle",
  Walk: "Walk",
  Death: "Death",
};

/** A hostile: a round body with one eye on two legs, and its gun on top. */
class Drone extends Figure {
  private readonly mount = new Group();
  private readonly gun: Object3D;
  private readonly gunScale: number;

  constructor({ drone, gun }: Models) {
    super(drone);
    this.gunScale = MOUNTED / gun.length;
    this.gun = gun.gltf.scene.clone();
    this.gun.visible = false;
    // The barrel goes to the front.
    this.gun.rotation.y = -Math.PI / 2;
    this.muzzle.position.copy(gun.muzzle);
    this.gun.add(this.muzzle);
    this.mount.add(this.gun);

    const { max } = new Box3().setFromObject(this.body);
    this.mount.position.y = max.y + MOUNT_ABOVE;
    this.bone(HEAD).attach(this.mount);
    this.paint();
  }

  protected hold({ gun, poses }: Look): void {
    if (gun) {
      this.gun.scale.set(...GUN_SHAPES[gun]).multiplyScalar(this.gunScale);
      this.gun.visible = true;
    }
    const raised = poses
      .filter(({ clip }) => clip.startsWith("Idle_Gun_"))
      .reduce((sum, { weight }) => sum + weight, 0);
    this.gun.rotation.z = -LOWERED * (1 - raised);
  }

  protected nameOf(clip: Clip): string {
    return DRONE_CLIPS[clip];
  }

  protected materialOf({ name }: MeshLambertMaterial): Material {
    if (name === "Eye") return new MeshBasicMaterial({ color: DRONE_EYE });
    return new MeshLambertMaterial({ color: DRONE_COLORS[name] ?? DRONE_DARK });
  }
}
