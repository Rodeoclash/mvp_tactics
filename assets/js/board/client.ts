import { Eye, type Point } from "./eye";
import { Minimap } from "./minimap";
import { drawOverlay } from "./overlay";
import {
  type ButtonState,
  type Command,
  commandForKey,
  Panel,
  type PanelState,
  type Strip,
  type ViewCommand,
} from "./panel";
import {
  actionText,
  coneTint,
  nameOf,
  Playback,
  type Recording,
} from "./playback";
import type { Mark, Scene, Stand, Way } from "./scene";
import { Stage } from "./stage";
import type {
  ActionEvent,
  Draft,
  EndedEvent,
  LockedEvent,
  Order,
  PlanningEvent,
  Preview,
  Reply,
  TeamDraftEvent,
  Tile,
  View,
} from "./wire";

const PROBE_INTERVAL_MS = 80;

const YOUR_COLOR = "#ffe14d";
const TEAM_COLOR = "#4de1c8";
const SEES_COLOR = "#6fb7ff";

/** Pixels in a millisecond, while an arrow key is down. */
const SCROLL_SPEED = 0.9;
/** Which way the board moves. */
const ARROWS: Record<string, [number, number]> = {
  ArrowLeft: [1, 0],
  ArrowRight: [-1, 0],
  ArrowUp: [0, 1],
  ArrowDown: [0, -1],
};
/** For each pixel of the wheel. */
const ZOOM_SPEED = 0.0015;
/** Pixels of a wheel that counts in lines. */
const WHEEL_LINE = 33;

const REASONS: Record<string, string> = {
  no_such_character: "You have no character in this match",
  dead: "You are dead",
  invalid_draft: "The server did not understand the order",
  no_cone: "You have no cone up to hold",
  not_enough_points: "Not enough points",
  no_steps_left: "No steps left in this turn",
  outside_map: "Outside the map",
  not_walkable: "Nobody can stand there",
  no_path: "No way there",
  own_tile: "You will be standing there yourself",
  out_of_range: "Out of range",
  out_of_arc: "Not in front of you at that step: face it first (T)",
  not_now: "Not now: the plan is locked or the phase is over",
  no_answer: "No answer from the server",
};

const OUTCOMES: Record<EndedEvent["outcome"], string> = {
  a: "Squad A wins",
  b: "Squad B wins",
  hostile: "The hostiles win",
  draw: "Draw",
};

type Tool = "go" | "sprint" | "narrow" | "medium" | "wide" | "shot" | "face";
type Phase = "waiting" | "planning" | "action" | "ended";
type Push = (event: "draft" | "probe", draft: Draft) => Promise<Reply>;

declare global {
  interface Window {
    /** For the browser test. Where the middle of a tile is, in pixels of the viewport. */
    __board?: { tileCenter(x: number, y: number): Point };
  }
}

/**
 * The board of one player. It keeps what it was sent and the orders that were given, and
 * shows both. Nothing about the game is worked out here.
 */
export class BoardClient {
  private readonly canvas = document.createElement("canvas");
  private readonly overlay = document.createElement("canvas");
  private readonly context: CanvasRenderingContext2D;
  private readonly stage: Stage;
  private readonly eye = new Eye();
  private readonly minimap: Minimap;
  private readonly panel: Panel;
  private readonly observer: ResizeObserver;
  private frame: number | null = null;

  /** Where the mouse is on the canvas. */
  private mouse: Point | null = null;
  private dragging = false;
  /** Arrow keys that are down, and until when the board has followed them. */
  private readonly arrows = new Set<string>();
  private scrolledAt = 0;

  private phase: Phase = "waiting";
  private planning: PlanningEvent | null = null;
  private ended: EndedEvent | null = null;
  private recording: Recording | null = null;
  private playback: Playback | null = null;
  private shownStep = -1;

  private draft: Draft = { hold: false, orders: [] };
  private preview: Preview | null = null;
  private team = new Map<number, Preview>();
  private locked = false;
  private refusal: string | null = null;

  private tool: Tool = "go";
  private hover: Tile | null = null;
  private pointedStep: number | null = null;

  /** Changes of the draft that wait for the answer to the one before them. */
  private edits: ((draft: Draft) => Draft)[] = [];
  private sending = false;
  /** Goes up with each planning phase, so that answers to an earlier one are dropped. */
  private epoch = 0;

  /** The answer for the tile under the mouse. */
  private probe: { tile: Tile; reply: Reply } | null = null;
  /** Goes up whenever the question changes, so that late answers are dropped. */
  private probeNumber = 0;
  private probeTimer: number | undefined;
  private probedAt = 0;

  constructor(
    private readonly board: HTMLElement,
    private readonly push: Push,
  ) {
    const context = this.overlay.getContext("2d");
    if (!context) throw new Error("the browser has no 2d canvas");
    this.context = context;
    this.overlay.className = "board-overlay";

    board.append(this.canvas, this.overlay);
    this.stage = new Stage(this.canvas, () => this.requestDraw());
    this.minimap = new Minimap(board, ({ x, y }) => {
      this.eye.centre(x, y);
      this.viewMoved();
    });
    this.panel = new Panel(board, this.run, (step) => {
      this.pointedStep = step;
      this.requestDraw();
    });

    this.canvas.addEventListener("pointerdown", this.onPointerDown);
    this.canvas.addEventListener("pointermove", this.onPointerMove);
    this.canvas.addEventListener("pointerup", this.onPointerUp);
    this.canvas.addEventListener("pointercancel", this.onPointerUp);
    this.canvas.addEventListener("pointerleave", () => {
      this.mouse = null;
      this.setHover(null);
    });
    this.canvas.addEventListener("click", this.onClick);
    this.canvas.addEventListener("wheel", this.onWheel, { passive: false });
    // The right button scrolls, and the middle one must not start the browser's scrolling.
    this.canvas.addEventListener("contextmenu", (event) =>
      event.preventDefault(),
    );
    this.canvas.addEventListener("mousedown", (event) => {
      if (event.button === 1) event.preventDefault();
    });
    window.addEventListener("keydown", this.onKeyDown);
    window.addEventListener("keyup", this.onKeyUp);
    window.addEventListener("blur", this.onBlur);
    window.__board = { tileCenter: (x, y) => this.tileCenter(x, y) };

    this.refresh();
    this.observer = new ResizeObserver(() => this.resize());
    this.observer.observe(board);
  }

  destroy(): void {
    this.observer.disconnect();
    window.removeEventListener("keydown", this.onKeyDown);
    window.removeEventListener("keyup", this.onKeyUp);
    window.removeEventListener("blur", this.onBlur);
    this.stage.destroy();
    if (this.frame !== null) cancelAnimationFrame(this.frame);
    clearTimeout(this.probeTimer);
    delete window.__board;
  }

  // Events of the server

  onPlanning(event: PlanningEvent): void {
    this.epoch++;
    this.edits = [];
    this.sending = false;
    this.phase = "planning";
    this.planning = event;
    this.ended = null;
    this.playback = null;
    this.probe = null;
    this.draft = event.draft ?? { hold: false, orders: [] };
    this.preview = event.preview;
    this.team = new Map(event.team.map(({ id, preview }) => [id, preview]));
    this.locked = event.you !== null && event.ready.includes(event.you);
    this.refusal = null;
    const { map } = event.view;
    this.eye.setMap(map.width, map.height, map.levels.length);
    this.centreOnYou();
    this.askProbe();
    this.refresh();
  }

  onTeamDraft({ id, preview }: TeamDraftEvent): void {
    this.team.set(id, preview);
    this.requestDraw();
  }

  onLocked({ locked }: LockedEvent): void {
    this.locked = locked;
    if (locked) this.edits = [];
    this.askProbe();
    this.refresh();
  }

  onAction(event: ActionEvent): void {
    this.phase = "action";
    this.edits = [];
    this.refusal = null;
    // The planning phase always comes first, also for somebody who joins late.
    if (this.planning) {
      const names = { ...this.planning.names, ...event.names };
      this.planning = { ...this.planning, names, preview: this.preview };
      this.recording = { before: this.planning, action: event };
      this.play(false);
    }
    this.askProbe();
    this.refresh();
  }

  onEnded(event: EndedEvent): void {
    this.phase = "ended";
    this.ended = event;
    this.playback = null;
    this.askProbe();
    this.refresh();
  }

  // Input

  private readonly onPointerDown = (event: PointerEvent): void => {
    if (event.button === 0) return;
    this.dragging = true;
    this.canvas.setPointerCapture(event.pointerId);
  };

  private readonly onPointerMove = (event: PointerEvent): void => {
    const before = this.mouse;
    this.mouse = { x: event.offsetX, y: event.offsetY };
    if (this.dragging && before) {
      this.eye.drag(this.mouse.x - before.x, this.mouse.y - before.y);
      this.viewMoved();
    } else {
      this.setHover(this.tileAt(this.mouse));
    }
  };

  private readonly onPointerUp = (): void => {
    this.dragging = false;
  };

  private readonly onWheel = (event: WheelEvent): void => {
    event.preventDefault();
    const lines = event.deltaMode === WheelEvent.DOM_DELTA_LINE;
    const pixels = event.deltaY * (lines ? WHEEL_LINE : 1);
    const at = { x: event.offsetX, y: event.offsetY };
    this.eye.zoom(Math.exp(-pixels * ZOOM_SPEED), at);
    this.viewMoved();
  };

  private readonly onKeyUp = (event: KeyboardEvent): void => {
    this.arrows.delete(event.key);
  };

  private readonly onBlur = (): void => {
    this.arrows.clear();
  };

  private readonly onClick = (event: MouseEvent): void => {
    const tile = this.tileAt({ x: event.offsetX, y: event.offsetY });
    if (tile) this.give(orderFor(this.tool, tile));
  };

  private readonly onKeyDown = (event: KeyboardEvent): void => {
    const { target } = event;
    const typing =
      target instanceof HTMLElement &&
      (target.isContentEditable || target.matches("input, textarea, select"));
    if (typing || event.ctrlKey || event.metaKey || event.altKey) return;

    if (event.key in ARROWS) {
      event.preventDefault();
      if (this.arrows.size === 0) this.scrolledAt = performance.now();
      this.arrows.add(event.key);
      this.requestDraw();
      return;
    }
    const command = commandForKey(event.key);
    if (!command) return;
    event.preventDefault();
    if (!event.repeat) this.run(command);
  };

  private readonly run = (command: Command | ViewCommand): void => {
    switch (command) {
      case "turn-left":
        this.eye.setSide(this.eye.side - 1);
        this.viewMoved();
        break;
      case "turn-right":
        this.eye.setSide(this.eye.side + 1);
        this.viewMoved();
        break;
      case "centre":
        this.centreOnYou();
        this.viewMoved();
        break;
      case "wait":
        this.give(["wait"]);
        break;
      case "undo":
        if (this.draft.orders.length > 0) {
          this.edit(({ hold, orders }) => ({
            hold,
            orders: orders.slice(0, -1),
          }));
        }
        break;
      case "clear":
        this.edit(({ hold }) => ({ hold, orders: [] }));
        break;
      case "hold":
        if (this.hasConeUp()) {
          this.edit(({ hold, orders }) => ({ hold: !hold, orders }));
        }
        break;
      case "replay":
        this.toggleReplay();
        break;
      case "help":
        this.panel.toggleHelp();
        break;
      default:
        this.tool = command;
        this.askProbe();
        this.refresh();
    }
  };

  /** What is under the mouse is another tile now. */
  private viewMoved(): void {
    if (this.mouse) this.setHover(this.tileAt(this.mouse));
    this.requestDraw();
  }

  private centreOnYou(): void {
    const you = this.planning?.you;
    const pawns = this.scene(performance.now())?.pawns;
    const pawn = pawns?.find(({ id }) => id === you);
    if (pawn) this.eye.centre(pawn.at[0] + 0.5, pawn.at[1] + 0.5);
  }

  private setHover(tile: Tile | null): void {
    if (tile?.join() === this.hover?.join()) return;
    this.hover = tile;
    this.askProbe();
    this.requestDraw();
  }

  // The draft

  private canPlan(): boolean {
    return (
      this.phase === "planning" &&
      !this.locked &&
      !this.playback &&
      this.planning?.alive === true &&
      this.planning.you !== null
    );
  }

  private hasConeUp(): boolean {
    const { you, view } = this.planning ?? {};
    return view?.own.some(({ id, cone }) => id === you && cone) ?? false;
  }

  private give(order: Order): void {
    this.edit(({ hold, orders }) => ({ hold, orders: [...orders, order] }));
  }

  private edit(change: (draft: Draft) => Draft): void {
    if (!this.canPlan()) return;
    this.edits.push(change);
    if (!this.sending) void this.sendEdits();
  }

  /** One at a time, because each builds on a draft that the server has taken. */
  private async sendEdits(): Promise<void> {
    const { epoch } = this;
    this.sending = true;
    for (let change = this.edits.shift(); change; change = this.edits.shift()) {
      const draft = change(this.draft);
      const reply = await this.ask("draft", draft);
      if (epoch !== this.epoch) return;

      if (reply.ok) {
        this.draft = draft;
        this.preview = reply.preview;
        this.refusal = null;
      } else {
        this.refusal = reply.reason;
      }
      // The next question waits until the mouse moves on. Asked now, the order that was
      // just given would show twice.
      this.probeNumber++;
      this.probe = null;
      this.refresh();
    }
    this.sending = false;
  }

  private async ask(event: "draft" | "probe", draft: Draft): Promise<Reply> {
    try {
      return await this.push(event, draft);
    } catch {
      // The connection is gone, or the page did not answer in time.
      return { ok: false, reason: "no_answer" };
    }
  }

  /** Asks what a click would do, now or when the last question is long enough ago. */
  private askProbe(): void {
    this.probeNumber++;
    if (!this.canPlan() || !this.hover) {
      if (this.probe) {
        this.probe = null;
        this.refresh();
      }
      return;
    }
    if (this.probeTimer !== undefined) return;
    const wait = this.probedAt + PROBE_INTERVAL_MS - performance.now();
    this.probeTimer = window.setTimeout(
      () => void this.sendProbe(),
      Math.max(0, wait),
    );
  }

  private async sendProbe(): Promise<void> {
    this.probeTimer = undefined;
    const { hover: tile, probeNumber, draft } = this;
    if (!tile || !this.canPlan()) return;

    this.probedAt = performance.now();
    const orders = [...draft.orders, orderFor(this.tool, tile)];
    const reply = await this.ask("probe", { hold: draft.hold, orders });
    if (probeNumber !== this.probeNumber) return;
    this.probe = { tile, reply };
    this.refresh();
  }

  /** The preview to show: with the order under the mouse if there is one. */
  private shownPreview(): Preview | null {
    return this.probe?.reply.ok ? this.probe.reply.preview : this.preview;
  }

  // Playback

  private toggleReplay(): void {
    if (this.playback?.isReplay) this.playback = null;
    else if (this.recording && this.phase !== "action") this.play(true);
    this.askProbe();
    this.refresh();
  }

  private play(isReplay: boolean): void {
    if (!this.recording) return;
    this.playback = new Playback(this.recording, isReplay, performance.now());
    this.shownStep = -1;
  }

  // Showing

  private refresh(): void {
    this.mirror();
    this.panel.show(this.panelState());
    this.requestDraw();
  }

  /**
   * Puts some of the state on the element for the browser test. LiveView removes data
   * attributes that it did not render, so this has to run again after each of its updates.
   */
  mirror(): void {
    const { dataset } = this.board;
    dataset.phase = this.phase;
    dataset.turn = String(this.planning?.turn ?? "");
    dataset.orders = String(this.draft.orders.length);
    dataset.refusal = this.refusal ?? "";
    dataset.locked = String(this.locked);
    dataset.tool = this.tool;
    dataset.playingStep = String(this.playingStep() ?? "");
  }

  private playingStep(): number | null {
    const now = performance.now();
    if (!this.playback || this.playback.isOver(now)) return null;
    return this.playback.recording.action.steps[this.playback.index(now)].step;
  }

  private panelState(): PanelState {
    const idle = !this.canPlan();
    const noOrders = idle || this.draft.orders.length === 0;
    const tool = (name: Tool): ButtonState => ({
      active: this.tool === name,
      disabled: idle,
    });
    return {
      buttons: {
        go: tool("go"),
        sprint: tool("sprint"),
        narrow: tool("narrow"),
        medium: tool("medium"),
        wide: tool("wide"),
        shot: tool("shot"),
        face: tool("face"),
        wait: { disabled: idle },
        undo: { disabled: noOrders },
        clear: { disabled: noOrders },
        hold: {
          hidden: !this.hasConeUp(),
          disabled: idle,
          ...this.holdState(),
        },
        replay: {
          active: this.playback?.isReplay,
          disabled: !this.recording || this.phase === "action",
        },
      },
      ...this.messageState(),
      strip: this.stripState(),
    };
  }

  /** Only a cone that is paid for is held, whatever the plan asks for. */
  private holdState(): ButtonState {
    if (!this.draft.hold) return { active: false, label: "Hold: no" };
    const upkeep = this.preview?.upkeep ?? 0;
    return upkeep > 0
      ? { active: true, label: `Hold: yes, ${upkeep} pts` }
      : { active: false, label: "Hold: no, acts in step 1" };
  }

  private messageState(): Pick<PanelState, "message" | "tone"> {
    const plain = (message: string) => ({ message, tone: "plain" as const });

    if (this.playback) {
      const { action } = this.playback.recording;
      const step = this.playingStep();
      const what = this.playback.isReplay ? "Replay of turn" : "Turn";
      const where = step === null ? "" : `, step ${step}`;
      return plain(`${what} ${action.turn}${where}`);
    }
    if (this.ended) {
      return { message: OUTCOMES[this.ended.outcome], tone: "outcome" };
    }
    if (this.phase !== "planning" || !this.planning) return plain("");
    if (this.refusal) {
      const message = REASONS[this.refusal] ?? this.refusal;
      return { message, tone: "refused" };
    }
    if (this.planning.you === null) return plain("You are watching");
    if (!this.planning.alive) return plain("You are dead, and watch");
    if (this.locked) return plain("Your plan is locked in");

    const short = this.preview?.orders.findIndex((order) => !order.complete);
    if (short !== undefined && short >= 0) {
      const upkeep = this.preview?.upkeep
        ? `. Holding the cone costs ${this.preview.upkeep} points (K to drop it)`
        : "";
      const text = `Order ${short + 1} is cut short: no steps or points left`;
      return plain(text + upkeep);
    }
    return plain("");
  }

  private stripState(): Strip | null {
    if (this.playback) return this.playback.strip(performance.now());
    const preview = this.shownPreview();
    if (this.phase !== "planning" || !preview) return null;
    return previewStrip(preview, this.draft.orders.length);
  }

  private scene(now: number): Scene | null {
    if (this.playback) return this.playback.scene(now);
    if (!this.planning) return null;
    const scene = viewScene(
      this.ended?.view ?? this.planning.view,
      this.planning,
    );
    if (this.phase === "planning") this.addPlans(scene, this.planning);
    return scene;
  }

  private addPlans(scene: Scene, planning: PlanningEvent): void {
    const preview = this.shownPreview();
    if (preview) {
      const { sees } = preview.end;
      scene.tints.push({ tiles: sees, color: SEES_COLOR, alpha: 0.16 });
    }

    for (const [id, preview] of this.team) {
      for (const cone of preview.cones) {
        scene.tints.push(coneTint(cone.tiles, false, false));
      }
      scene.ways.push(wayOf(preview, TEAM_COLOR, false));
      scene.stands.push(...standOf(id, preview, preview.end, TEAM_COLOR));
    }

    if (preview && planning.you !== null) {
      const spot = preview.steps.find(({ step }) => step === this.pointedStep);
      const place = spot ?? preview.end;
      scene.stands.push(...standOf(planning.you, preview, place, YOUR_COLOR));
      for (const { tiles, from_step, to_step } of preview.cones) {
        const bright =
          !spot ||
          (from_step <= spot.step && (to_step ?? spot.step) >= spot.step);
        scene.tints.push(coneTint(tiles, true, bright));
      }
      scene.ways.push(wayOf(preview, YOUR_COLOR, true));
      scene.spot = spot?.tile ?? null;
      scene.marks.push(...this.chanceMarks(preview, planning.view));
      if (this.canPlan() && this.tool === "shot") {
        // The better the chance, the stronger the colour.
        for (const [x, y, pct] of preview.end.chances) {
          scene.tints.push({
            tiles: [[x, y]],
            color: "#ff7a45",
            alpha: pct / 250,
          });
        }
      }
    }

    scene.hover = this.hover;
    if (this.probe && !this.probe.reply.ok) {
      const { reason } = this.probe.reply;
      scene.marks.push({
        tile: this.probe.tile,
        text: REASONS[reason] ?? reason,
        color: "#ff8f8f",
      });
    }
  }

  /** Chances to hit: of the shots in the plan, and from where it ends. */
  private chanceMarks(preview: Preview, view: View): Mark[] {
    const marks: Mark[] = [];
    for (const { action, step, target, hit_pct } of preview.steps) {
      if (action === "shot" && target) {
        const text = `shot in step ${step}: ${hit_pct}%`;
        marks.push({ tile: target, text, color: "#ff7a45" });
      }
    }

    const tiles = view.enemies.map(({ tile }) => tile);
    const { hover } = this;
    if (hover && !tiles.some((tile) => tile.join() === hover.join())) {
      tiles.push(hover);
    }
    for (const tile of tiles) {
      const chance = preview.end.chances.find(
        ([x, y]) => x === tile[0] && y === tile[1],
      );
      if (chance) {
        marks.push({ tile, text: `${chance[2]}%`, color: "#ffffff" });
      }
    }
    return marks;
  }

  // The canvases

  private requestDraw(): void {
    this.frame ??= requestAnimationFrame(() => this.drawFrame());
  }

  private drawFrame(): void {
    this.frame = null;
    const now = performance.now();

    if (this.playback) {
      const over = this.playback.isOver(now);
      if (over && this.playback.isReplay) {
        this.toggleReplay();
        return;
      }
      const shown = over ? null : this.playback.index(now);
      if (shown !== this.shownStep) {
        this.shownStep = shown ?? -1;
        this.mirror();
        this.panel.show(this.panelState());
      }
      if (!over) this.requestDraw();
    }

    if (this.arrows.size > 0) this.scroll(now);

    const scene = this.scene(now);
    if (!scene) return;
    this.stage.draw(scene, this.eye);
    const scale = window.devicePixelRatio;
    this.context.setTransform(scale, 0, 0, scale, 0, 0);
    this.context.clearRect(0, 0, this.overlay.width, this.overlay.height);
    drawOverlay(this.context, this.eye, scene);
    this.minimap.draw(scene, this.eye);
  }

  private scroll(now: number): void {
    const distance = (now - this.scrolledAt) * SCROLL_SPEED;
    this.scrolledAt = now;
    for (const key of this.arrows) {
      const [dx, dy] = ARROWS[key];
      this.eye.drag(dx * distance, dy * distance);
    }
    this.viewMoved();
  }

  private resize(): void {
    const scale = window.devicePixelRatio;
    const { top, bottom } = this.panel.margins();
    const width = this.board.clientWidth;
    // Only down to the strip: a canvas that goes on behind something opaque was shown
    // without its top by the browser of the test, which draws in software.
    const height = this.board.clientHeight - bottom;
    this.stage.resize(width, height);
    this.overlay.width = Math.round(width * scale);
    this.overlay.height = Math.round(height * scale);
    this.overlay.style.width = `${width}px`;
    this.overlay.style.height = `${height}px`;
    this.panel.layOut();
    this.eye.setArea({ width, height, top });
    this.minimap.layOut(top);
    // At once, because a canvas is empty after its size was set.
    if (this.frame !== null) cancelAnimationFrame(this.frame);
    this.drawFrame();
  }

  private tileAt(point: Point): Tile | null {
    return this.planning ? this.eye.pick(point) : null;
  }

  private tileCenter(x: number, y: number): Point {
    if (!this.planning) throw new Error("the board has no map yet");
    const { left, top } = this.canvas.getBoundingClientRect();
    const center = this.eye.project(x + 0.5, y + 0.5);
    return { x: left + center.x, y: top + center.y };
  }
}

function orderFor(tool: Tool, tile: Tile): Order {
  switch (tool) {
    case "go":
    case "sprint":
    case "shot":
    case "face":
      return [tool, tile];
    default:
      return ["overwatch", tile, tool];
  }
}

function viewScene(view: View, planning: PlanningEvent): Scene {
  const label = (id: number) => nameOf(planning, id);
  const { side } = view;
  return {
    map: view.map,
    doors: view.doors,
    visible: view.visible,
    squad: side,
    maxHealth: planning.max_health,
    tints: [],
    pawns: [
      ...view.own
        .filter(({ alive }) => alive)
        .map(({ id, tile, facing, health }) => ({
          id,
          side,
          at: tile,
          facing,
          health,
          label: label(id),
          you: id === planning.you,
          walked: null,
        })),
      ...view.enemies.map(({ id, side, tile, facing, health }) => ({
        id,
        side,
        at: tile,
        facing,
        health,
        label: label(id),
        you: false,
        walked: null,
      })),
    ],
    stands: [],
    bodies: [
      ...view.own
        .filter(({ alive }) => !alive)
        .map(({ id, tile }) => ({ id, side, tile, label: label(id) })),
      ...view.bodies.map((body) => ({ ...body, label: label(body.id) })),
    ],
    ghosts: view.ghosts.map((ghost) => ({ ...ghost, label: label(ghost.id) })),
    trails: view.trails,
    ways: [],
    shots: [],
    marks: [],
    hover: null,
    spot: null,
  };
}

/** Nothing if the plan leaves the character as it is. */
function standOf(
  id: number,
  { start }: Preview,
  { tile, facing }: Pick<Stand, "tile" | "facing">,
  color: string,
): Stand[] {
  const moved = tile.join() !== start.tile.join();
  if (!moved && facing.join() === start.facing.join()) return [];
  return [{ id, tile, facing, color, moved }];
}

function wayOf(preview: Preview, color: string, strong: boolean): Way {
  return {
    tiles: [preview.start.tile, ...preview.steps.flatMap(({ path }) => path)],
    steps: preview.steps.flatMap(({ path, step }) => path.map(() => step)),
    color,
    strong,
  };
}

/** `given` is how many orders the draft has. Any after them are only a probe. */
function previewStrip(preview: Preview, given: number): Strip {
  const { start, upkeep, steps, cones, banks } = preview;
  const end = ["End", `banks ${banks}`];
  for (const { width, from_step, to_step } of cones) {
    if (from_step > steps.length) end.push(`${width}: armed next turn`);
    else if (to_step === null) end.push(`${width}: still up`);
  }

  return {
    start: [
      "Start",
      `${start.points} pts`,
      `bank ${start.bank}`,
      `upkeep paid ${upkeep}`,
    ],
    cells: steps.map((step) => ({
      step: step.step,
      action:
        actionText(step.action, step.width) +
        (step.hit_pct === null ? "" : ` ${step.hit_pct}%`),
      order: step.order === null ? null : step.order + 1,
      tentative: step.order !== null && step.order >= given,
      points: step.points,
      bank: step.bank,
      cones: cones.map(({ width, from_step, to_step }) => {
        if (step.step < from_step) return { label: width, armed: false };
        if (to_step !== null && step.step > to_step) return null;
        return { label: `${width}: armed`, armed: true };
      }),
      playing: false,
    })),
    end,
  };
}
