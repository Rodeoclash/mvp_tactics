import { Eye, type Point } from "./eye";
import { Minimap } from "./minimap";
import { drawOverlay } from "./overlay";
import { coneTint, nameOf, Playback, type Recording } from "./playback";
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

/** Which way the view goes, to the right and down. */
const SCROLL_KEYS: Record<string, [number, number]> = {
  arrowleft: [-1, 0],
  a: [-1, 0],
  arrowright: [1, 0],
  d: [1, 0],
  arrowup: [0, -1],
  w: [0, -1],
  arrowdown: [0, 1],
  s: [0, 1],
};
/** Pixels that the mouse may move in a right click. More is a drag. */
const CLICK_SLACK = 5;
/** For each pixel of the wheel. */
const ZOOM_SPEED = 0.0015;
/** Pixels of a wheel that counts in lines. */
const WHEEL_LINE = 33;

/** What the next click on a tile does. Each is the command of a button, too. */
const TOOLS = ["move", "narrow", "medium", "wide", "shot", "face"] as const;
type Tool = (typeof TOOLS)[number];
type Phase = "waiting" | "planning" | "action" | "ended";
type Push = (event: "draft" | "probe", draft: Draft) => Promise<Reply>;

const NO_ANSWER = {
  ok: false,
  reason: "no_answer",
  text: "No answer from the server",
} as const;

declare global {
  interface Window {
    /** For the browser tests. */
    __board?: {
      /** Where the middle of a tile is, in pixels of the viewport. */
      tileCenter(x: number, y: number): Point;
      /** Whether nothing is moving, or about to: no other picture was asked for. */
      isStill(): boolean;
    };
  }
}

interface Edit {
  change: (draft: Draft) => Draft;
  /** What was chosen for it. It is chosen again if the server refuses. */
  tool: Tool;
}

/**
 * The board of one player, and what the keys and the buttons of the panel do. It keeps what
 * it was sent and the orders that were given. Nothing about the game is worked out here.
 * docs/hud.md says how it shares the work with the page.
 */
export class BoardClient {
  private readonly canvas = document.createElement("canvas");
  private readonly overlay = document.createElement("canvas");
  private readonly context: CanvasRenderingContext2D;
  private readonly stage: Stage;
  private readonly eye = new Eye();
  private readonly minimap: Minimap;
  private readonly caption = document.createElement("div");
  private readonly observer: ResizeObserver;
  private frame: number | null = null;

  /** Where the mouse is on the canvas. */
  private mouse: Point | null = null;
  private dragging = false;
  /** Pixels since the button went down. */
  private dragged = 0;
  /** Keys that are down and scroll. */
  private readonly scrolling = new Set<string>();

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
  /** The last draft got no answer. What the server refuses, the page shows. */
  private unanswered = false;

  private tool: Tool = "move";
  private hover: Tile | null = null;
  private pointedStep: number | null = null;

  /** Changes of the draft that wait for the answer to the one before them. */
  private edits: Edit[] = [];
  private sending = false;
  /** Ready was pressed while some of them waited. The page would lock the plan without those. */
  private heldReady: HTMLButtonElement | null = null;
  /** Goes up with each planning phase, so that answers to an earlier one are dropped. */
  private epoch = 0;

  /** The answer for the tile under the mouse. */
  private probe: { tile: Tile; reply: Reply } | null = null;
  /** Goes up whenever the question changes, so that late answers are dropped. */
  private probeNumber = 0;
  private probeTimer: number | undefined;
  private probedAt = 0;

  /** By the `data-command` of the buttons. */
  private readonly commands: Record<string, () => void> = {
    "view-left": () => this.turnView(-1),
    "view-right": () => this.turnView(1),
    centre: () => this.centreOnYou(true),
    wait: () => this.give(["wait"]),
    undo: () =>
      this.edit(({ hold, orders }) => ({ hold, orders: orders.slice(0, -1) })),
    clear: () => this.edit(({ hold }) => ({ hold, orders: [] })),
    hold: () => this.edit(({ hold, orders }) => ({ hold: !hold, orders })),
    replay: () => this.toggleReplay(),
    ...Object.fromEntries(
      TOOLS.map((tool) => [
        tool,
        () => this.choose(tool === this.tool ? "move" : tool),
      ]),
    ),
  };

  constructor(
    private readonly board: HTMLElement,
    private readonly panel: HTMLElement,
    private readonly push: Push,
  ) {
    const context = this.overlay.getContext("2d");
    if (!context) throw new Error("the browser has no 2d canvas");
    this.context = context;
    this.overlay.className = "board-overlay";
    this.caption.className = "board-caption";

    board.append(this.canvas, this.overlay, this.caption);
    this.stage = new Stage(this.canvas, () => this.requestDraw());
    this.minimap = new Minimap(board, ({ x, y }) => {
      this.eye.centre(x, y);
      this.viewMoved();
    });

    this.canvas.addEventListener("pointerdown", this.onPointerDown);
    this.canvas.addEventListener("pointermove", this.onPointerMove);
    this.canvas.addEventListener("pointerup", this.onPointerUp);
    this.canvas.addEventListener("pointercancel", () => {
      this.dragging = false;
    });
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
    panel.addEventListener("click", this.onPanelClick);
    // A button that had the focus would be pressed again by Enter, the key for Ready.
    panel.addEventListener("mousedown", (event) => {
      const { target } = event;
      if (target instanceof Element && target.closest("button")) {
        event.preventDefault();
      }
    });
    panel.addEventListener("mouseover", ({ target }) => this.pointAt(target));
    panel.addEventListener("mouseleave", () => this.pointAt(null));
    window.addEventListener("keydown", this.onKeyDown);
    window.addEventListener("keyup", this.onKeyUp);
    window.addEventListener("blur", this.onBlur);
    window.__board = {
      tileCenter: (x, y) => this.tileCenter(x, y),
      isStill: () => this.frame === null,
    };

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
    const first = this.planning === null;
    this.epoch++;
    this.edits = [];
    this.heldReady = null;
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
    this.unanswered = false;
    this.tool = "move";
    const { map } = event.view;
    this.eye.setMap(map.width, map.height, map.levels.length);
    this.centreOnYou(!first);
    this.askProbe();
    this.refresh();
  }

  onTeamDraft({ id, preview }: TeamDraftEvent): void {
    this.team.set(id, preview);
    this.requestDraw();
  }

  onLocked({ locked }: LockedEvent): void {
    this.locked = locked;
    if (locked) {
      this.edits = [];
      this.tool = "move";
    }
    this.askProbe();
    this.refresh();
  }

  onAction(event: ActionEvent): void {
    this.phase = "action";
    this.edits = [];
    this.heldReady = null;
    this.unanswered = false;
    this.tool = "move";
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
    this.dragged = 0;
    this.canvas.setPointerCapture(event.pointerId);
  };

  private readonly onPointerMove = (event: PointerEvent): void => {
    const before = this.mouse;
    this.mouse = { x: event.offsetX, y: event.offsetY };
    if (this.dragging && before) {
      const dx = this.mouse.x - before.x;
      const dy = this.mouse.y - before.y;
      this.dragged += Math.abs(dx) + Math.abs(dy);
      this.eye.drag(dx, dy);
      this.viewMoved();
    } else {
      this.setHover(this.tileAt(this.mouse));
    }
  };

  private readonly onPointerUp = (event: PointerEvent): void => {
    const clicked = this.dragging && this.dragged <= CLICK_SLACK;
    this.dragging = false;
    if (clicked && event.button === 2) this.choose("move");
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
    if (this.scrolling.delete(event.key.toLowerCase())) this.steer();
  };

  private readonly onBlur = (): void => {
    this.scrolling.clear();
    this.steer();
  };

  private steer(): void {
    let [dx, dy] = [0, 0];
    for (const key of this.scrolling) {
      dx += SCROLL_KEYS[key][0];
      dy += SCROLL_KEYS[key][1];
    }
    this.eye.steer(dx, dy);
    this.requestDraw();
  }

  private readonly onClick = (event: MouseEvent): void => {
    const tile = this.tileAt({ x: event.offsetX, y: event.offsetY });
    if (!tile) return;
    if (this.playback?.isReplay) {
      // The click was at the board of the turn before.
      this.stopReplay();
      return;
    }
    this.give(orderFor(this.tool, tile));
    // A choice is for one click.
    this.tool = "move";
    this.refresh();
  };

  private readonly onPanelClick = (event: MouseEvent): void => {
    const { target } = event;
    if (!(target instanceof Element)) return;
    const ready = target.closest<HTMLButtonElement>("#ready-button");
    if (ready && this.edits.length > 0) {
      // LiveView listens on the window.
      event.stopPropagation();
      this.heldReady = ready;
      return;
    }
    const button = target.closest("button[data-command]:enabled");
    if (!(button instanceof HTMLButtonElement)) return;
    this.commands[button.dataset.command ?? ""]();
  };

  /** Shows where the character is after the order of the list that the mouse is on. */
  private pointAt(target: EventTarget | null): void {
    const row = target instanceof Element && target.closest("[data-step]");
    const step = row instanceof HTMLElement ? Number(row.dataset.step) : null;
    if (step === this.pointedStep) return;
    this.pointedStep = step;
    this.requestDraw();
  }

  private readonly onKeyDown = (event: KeyboardEvent): void => {
    const { target } = event;
    const typing =
      target instanceof HTMLElement &&
      (target.isContentEditable || target.matches("input, textarea, select"));
    if (typing || event.ctrlKey || event.metaKey || event.altKey) return;

    const key = event.key === " " ? "space" : event.key.toLowerCase();
    // Somebody who got to a button by Tab presses that one.
    const onButton = target instanceof HTMLButtonElement;
    if (onButton && (key === "enter" || key === "space")) return;

    if (key in SCROLL_KEYS) {
      event.preventDefault();
      this.scrolling.add(key);
      this.steer();
      return;
    }
    if (key === "escape") {
      this.choose("move");
      return;
    }
    const button = [
      ...this.panel.querySelectorAll<HTMLButtonElement>("button[data-keys]"),
    ].find(({ dataset }) => dataset.keys?.split(" ").includes(key));
    if (!button) return;
    event.preventDefault();
    if (!event.repeat) button.click();
  };

  private choose(tool: Tool): void {
    this.stopReplay();
    this.tool = tool;
    this.askProbe();
    this.refresh();
  }

  private turnView(quarters: number): void {
    this.eye.setSide(this.eye.side + quarters);
    this.viewMoved();
  }

  /** What is under the mouse is another tile now. */
  private viewMoved(): void {
    if (this.mouse) this.setHover(this.tileAt(this.mouse));
    this.requestDraw();
  }

  private centreOnYou(gliding: boolean): void {
    const you = this.planning?.you;
    const pawns = this.scene(performance.now())?.pawns;
    const pawn = pawns?.find(({ id }) => id === you);
    if (!pawn) return;
    const [x, y] = [pawn.at[0] + 0.5, pawn.at[1] + 0.5];
    if (gliding) this.eye.moveTo(x, y);
    else this.eye.centre(x, y);
    this.viewMoved();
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

  private give(order: Order): void {
    this.edit(({ hold, orders }) => ({ hold, orders: [...orders, order] }));
  }

  private edit(change: (draft: Draft) => Draft): void {
    this.stopReplay();
    if (!this.canPlan()) return;
    this.edits.push({ change, tool: this.tool });
    if (!this.sending) void this.sendEdits();
  }

  /** One at a time, because each builds on a draft that the server has taken. */
  private async sendEdits(): Promise<void> {
    const { epoch } = this;
    this.sending = true;
    for (let edit = this.edits.shift(); edit; edit = this.edits.shift()) {
      const draft = edit.change(this.draft);
      const reply = await this.ask("draft", draft);
      if (epoch !== this.epoch) return;

      if (reply.ok) {
        this.draft = draft;
        this.preview = reply.preview;
      } else {
        // The plan is not what it was when Ready was pressed.
        this.heldReady = null;
        if (this.tool === "move" && this.edits.length === 0) {
          this.tool = edit.tool;
        }
      }
      this.unanswered = !reply.ok && reply.reason === NO_ANSWER.reason;
      // The next question waits until the mouse moves on. Asked now, the order that was
      // just given would show twice.
      this.probeNumber++;
      this.probe = null;
      this.refresh();
    }
    this.sending = false;
    const ready = this.heldReady;
    this.heldReady = null;
    ready?.click();
  }

  private async ask(event: "draft" | "probe", draft: Draft): Promise<Reply> {
    try {
      return await this.push(event, draft);
    } catch {
      // The connection is gone, or the page did not answer in time.
      return NO_ANSWER;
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
    if (this.playback?.isReplay) {
      this.stopReplay();
    } else if (this.recording && this.phase !== "action") {
      this.play(true);
      this.askProbe();
      this.refresh();
    }
  }

  private stopReplay(): void {
    if (!this.playback?.isReplay) return;
    this.playback = null;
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
    this.caption.textContent = this.captionText();
    for (const tool of TOOLS) this.press(tool, tool === this.tool);
    this.press("replay", this.playback?.isReplay === true);
    this.requestDraw();
  }

  /** The page leaves `aria-pressed` of these buttons alone. */
  private press(command: string, pressed: boolean): void {
    this.panel
      .querySelector(`[data-command="${command}"]`)
      ?.setAttribute("aria-pressed", String(pressed));
  }

  /**
   * Puts some of the state on the element for the browser test. LiveView removes data
   * attributes that it did not render, so this has to run again after each of its updates.
   */
  mirror(): void {
    const { dataset } = this.board;
    dataset.phase = this.phase;
    dataset.turn = String(this.planning?.turn ?? "");
    dataset.playingStep = String(this.playingStep() ?? "");
  }

  private playingStep(): number | null {
    const now = performance.now();
    if (!this.playback || this.playback.isOver(now)) return null;
    return this.playback.recording.action.steps[this.playback.index(now)].step;
  }

  private captionText(): string {
    if (this.playback) {
      const { isReplay, recording } = this.playback;
      const step = this.playingStep();
      const what = isReplay ? "Replay of turn" : "Turn";
      const where = step === null ? "" : `, step ${step}`;
      const stop = isReplay ? ". V stops it" : "";
      return `${what} ${recording.action.turn}${where}${stop}`;
    }
    return this.unanswered ? NO_ANSWER.text : "";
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
      const label = nameOf(planning, id);
      scene.stands.push(
        ...standOf(id, preview, preview.end, TEAM_COLOR).map((stand) => ({
          ...stand,
          label,
        })),
      );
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
      scene.marks.push({
        tile: this.probe.tile,
        text: this.probe.reply.text,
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
        this.refresh();
      }
      if (!over) this.requestDraw();
    }

    const scene = this.scene(now);
    if (!scene) return;
    if (this.eye.advance(now, scene.follow ?? null)) this.viewMoved();
    this.stage.draw(scene, this.eye);
    const scale = window.devicePixelRatio;
    this.context.setTransform(scale, 0, 0, scale, 0, 0);
    this.context.clearRect(0, 0, this.overlay.width, this.overlay.height);
    drawOverlay(this.context, this.eye, scene);
    this.minimap.draw(scene, this.eye);
  }

  private resize(): void {
    const scale = window.devicePixelRatio;
    const width = this.board.clientWidth;
    const height = this.board.clientHeight;
    this.stage.resize(width, height);
    this.overlay.width = Math.round(width * scale);
    this.overlay.height = Math.round(height * scale);
    this.overlay.style.width = `${width}px`;
    this.overlay.style.height = `${height}px`;
    this.eye.setArea({ width, height });
    this.minimap.layOut();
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
    case "move":
      return ["go", tile];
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
        .map(({ id, tile, facing, health, cone }) => ({
          id,
          side,
          at: tile,
          facing,
          health,
          label: label(id),
          you: id === planning.you,
          aim: cone?.target ?? null,
        })),
      ...view.enemies.map(({ id, side, tile, facing, health }) => ({
        id,
        side,
        at: tile,
        facing,
        health,
        label: label(id),
        you: false,
        aim: null,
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
