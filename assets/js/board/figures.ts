import {
  type AnimationAction,
  type AnimationClip,
  AnimationMixer,
  Box3,
  BoxGeometry,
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
  type Pose,
  type Scene,
  SIDE_COLORS,
} from "./scene";
import { headingOf } from "./tracks";
import type { GunId, Kind, Tile } from "./wire";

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
const METAL = new Color("#3b424e");
const BURNT = new Color("#272b32");

const RESTING: Pose = { clip: "Idle_Gun", part: 0, weight: 1 };
const LYING: Pose = { clip: "Death", part: 1, weight: 1 };

// Of size 1, for the turret.
const BOX = new BoxGeometry();
const CYLINDER = new CylinderGeometry(1, 1, 1, 24);

// Flat on the ground. The front of the model is towards +z, and so is that of the pointer.
const RING = new RingGeometry(0.4, 0.46, 32).rotateX(-Math.PI / 2);
const POINTER = new CircleGeometry(0.17, 3)
  .rotateZ(-Math.PI / 2)
  .rotateX(-Math.PI / 2)
  .translate(0, 0, 0.47);

type Flat = Mesh<BufferGeometry, MeshBasicMaterial>;

interface Look {
  kind: Kind;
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
  /** Of a turret, how far it has gone to pieces, from 0 to 1. */
  wreck: number;
}

interface Model {
  body: GLTF;
  gun: GLTF;
  scale: number;
  /** The end of the barrel, in the units of the gun. */
  muzzle: Vector3;
}

/** The characters: turrets, and everybody else, made from one model. */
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
        figure =
          look.kind === "sentry"
            ? new Turret(look)
            : new Trooper(this.model, look);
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
    wreck: 0,
  };

  for (const pawn of scene.pawns) {
    const { id, kind, side, at, facing, gun, you, motion, aim, really } = pawn;
    const heading = headingOf(facing);
    const poses = [{ ...RESTING }];
    blend(poses, "Idle_Gun_Pointing", 0, aim.weight);
    looks.set(characterKey(id), {
      ...still,
      kind,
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
  for (const { id, kind, side, tile, facing, gun, turn } of scene.ghosts) {
    const color = scene.look?.known ?? SIDE_COLORS[side];
    const heading = headingOf(facing);
    const older = Math.max(0, scene.turn - turn - 1);
    const alpha = Math.max(FAINTEST, GHOST * FADING ** older);
    const look = { kind, at: tile, heading, color, alpha, gun, ring: color };
    looks.set(`ghost ${id}`, { ...still, ...look });
  }
  for (const { id, kind, side, tile, fall } of scene.bodies) {
    const part = fall?.part ?? 1;
    const isTurret = kind === "sentry";
    looks.set(characterKey(id), {
      ...still,
      kind,
      at: fall?.at ?? tile,
      heading: fall?.heading ?? null,
      poses: [{ ...LYING, part }],
      color: SIDE_COLORS[side],
      alpha: isTurret ? 1 : 1 - (1 - DEAD) * part,
      wreck: part,
      flash: fall?.flash ?? 0,
      gun: fall?.gun ?? null,
      ring: null,
      pointer: false,
    });
  }
  return looks;
}

/** What stands on the board for somebody, with the marks on the ground around it. */
abstract class Figure {
  readonly root = new Group();
  readonly muzzle = new Object3D();
  protected readonly materials: Material[] = [];
  private readonly ring: Flat;
  private readonly pointer: Flat;

  constructor(color: string) {
    this.ring = this.flat(RING, color);
    this.pointer = this.flat(POINTER, color);
    // Somebody who faces away would hide it.
    this.pointer.material.depthTest = false;
    this.pointer.renderOrder = 1;
    this.root.add(this.ring, this.pointer);
  }

  show(look: Look): void {
    const { at, heading, alpha, flash, glow, ring, pointer } = look;
    this.root.position.set(at[0] + 0.5, 0, at[1] + 0.5);
    if (heading !== null) this.root.rotation.y = heading;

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
    this.pose(look);
  }

  remove(): void {
    this.root.removeFromParent();
    for (const material of this.materials) material.dispose();
  }

  protected abstract pose(look: Look): void;

  private flat(geometry: BufferGeometry, color: string): Flat {
    const flat = new Mesh(geometry, new MeshBasicMaterial({ color }));
    this.materials.push(flat.material);
    flat.position.y = 0.03;
    return flat;
  }
}

class Trooper extends Figure {
  private readonly body: Object3D;
  private readonly held: Object3D;
  private readonly mixer: AnimationMixer;
  private readonly clips: AnimationClip[];
  private readonly actions = new Map<Clip, AnimationAction>();
  private posed = "";

  constructor({ body, gun, scale, muzzle }: Model, { color, kind }: Look) {
    super(color);
    this.body = clone(body.scene);
    this.body.scale.setScalar(scale);
    this.held = this.addGun(gun, muzzle);
    this.body.traverse((part) => this.paint(part, color));
    if (kind === "bot") this.addBand();
    this.mixer = new AnimationMixer(this.body);
    this.clips = body.animations;
    this.root.add(this.body);
  }

  override remove(): void {
    super.remove();
    this.mixer.uncacheRoot(this.body);
    // Each has a texture of its own on the graphics card.
    this.body.traverse((part) => {
      if (part instanceof SkinnedMesh) part.skeleton.dispose();
    });
  }

  protected pose({ twist, gun, poses }: Look): void {
    this.body.rotation.y = twist;
    if (gun) {
      this.held.scale.set(...GUN_SHAPES[gun]).multiplyScalar(GUN_SCALE);
      this.held.visible = true;
    }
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
    const held = gun.scene.clone();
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

  private bone(name: string): Object3D {
    const bone = this.body.getObjectByName(name);
    if (!bone) throw new Error(`the model has no bone ${name}`);
    return bone;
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
}

/** A base that stays as it is, and a head with a barrel that turns on it. */
class Turret extends Figure {
  private readonly head = new Group();
  private readonly painted: { material: MeshLambertMaterial; color: Color }[] =
    [];

  constructor({ color }: Look) {
    super(color);
    const side = this.paint(new Color(color));
    const metal = this.paint(METAL);
    const light = new MeshBasicMaterial({
      color: new Color(color).lerp(WHITE, 0.4),
    });
    this.materials.push(light);

    // Both are round, so they do not show that they turn with the rest.
    const foot = new Mesh(CYLINDER, metal);
    foot.scale.set(0.36, 0.14, 0.36);
    foot.position.y = 0.07;
    const column = new Mesh(CYLINDER, metal);
    column.scale.set(0.14, 0.5, 0.14);
    column.position.y = 0.35;

    const box = new Mesh(BOX, side);
    box.scale.set(0.44, 0.28, 0.46);
    const slit = new Mesh(BOX, light);
    slit.scale.set(0.3, 0.05, 0.02);
    slit.position.set(0, 0.07, 0.235);
    const barrel = new Mesh(CYLINDER, metal);
    barrel.scale.set(0.055, 0.5, 0.055);
    barrel.rotation.x = Math.PI / 2;
    barrel.position.set(0, -0.03, 0.46);
    this.muzzle.position.set(0, -0.03, 0.72);
    this.head.add(box, slit, barrel, this.muzzle);
    this.root.add(foot, column, this.head);
  }

  protected pose({ twist, wreck }: Look): void {
    for (const { material, color } of this.painted) {
      material.color.copy(color).lerp(BURNT, wreck);
    }
    // It tips over to the front and to one side.
    this.head.position.y = 0.72 - 0.1 * wreck;
    this.head.rotation.set(0.5 * wreck, twist, 0.35 * wreck, "YXZ");
  }

  private paint(color: Color): MeshLambertMaterial {
    const material = new MeshLambertMaterial();
    this.painted.push({ material, color });
    this.materials.push(material);
    return material;
  }
}
