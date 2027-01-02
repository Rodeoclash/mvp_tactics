import { type Edge, outerEdgesOf } from "./edges";
import { Eye, type Point } from "./eye";
import { Minimap } from "./minimap";
import { drawOverlay } from "./overlay";
import { Plans } from "./plans";
import { Playback, type Recording } from "./playback";
import type { Scene } from "./scene";
import { Stage } from "./stage";
import { dress, type StyleName, styleOf } from "./styles";
import type {
  ActionEvent,
  Draft,
  EndedEvent,
  LockedEvent,
  PlanningEvent,
  Preview,
  Reply,
  TeamDraftEvent,
  Tile,
} from "./wire";

const PROBE_INTERVAL_MS = 80;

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
/** Pixels from an edge of the window in which the pointer scrolls. */
const SCROLL_EDGE = 24;
/** For each pixel of the wheel. */
const ZOOM_SPEED = 0.0015;
/** Pixels of a wheel that counts in lines. */
const WHEEL_LINE = 33;

/** What the next click on a tile does. Each is the command of a button, too. */
const TOOLS = ["move", "aim"] as const;
type Tool = (typeof TOOLS)[number];
type Phase = "waiting" | "planning" | "action" | "ended";
type Push = (event: "draft" | "probe", draft: Draft) => Promise<Reply>;

const NO_PLAN: Draft = { move: null, aim: null };

const NO_ANSWER = { ok: false, reason: "no_answer" } as const;

declare global {
  interface Window {
    /** For the browser tests. */
    __board?: {
      /** Where the middle of a tile is, in pixels of the viewport. */
      tileCenter(x: number, y: number): Point;
      /** Whether the view is at rest, so that a tile stays where it is. */
      isStill(): boolean;
      /** Where the plan of each teammate ends, by its id, as it is drawn. */
      mateEnds(): Record<string, Tile>;
      /** Temporary, see styles.ts. A name that is not there is that of today. */
      setStyle(name: string): void;
      /** How many floor tiles the last picture filled with a colour. Temporary too. */
      filledTiles(): number;
    };
  }
}

/** A click on a tile, or no tile to take the whole plan back. */
type Edit = { tool: Tool; tile: Tile } | { tool: null };

/**
 * The board of one player, and what the keys and the buttons of the panel do. It keeps what
 * it was sent and the plan that was made. Nothing about the game is worked out here.
 * docs/hud.md says how it shares the work with the page.
 */
export class BoardClient {
  private readonly canvas = document.createElement("canvas");
  private readonly overlay = document.createElement("canvas");
  private readonly context: CanvasRenderingContext2D;
  private readonly stage: Stage;
  private readonly eye = new Eye();
  private readonly minimap: Minimap;
  private readonly observer: ResizeObserver;
  private frame: number | null = null;
  /** The view was moved, or still moves. */
  private viewMoves = false;

  /** Where the mouse is on the canvas. */
  private mouse: Point | null = null;
  private dragging = false;
  /** Pixels since the button went down. */
  private dragged = 0;
  /** Keys that are down and scroll. */
  private readonly scrolling = new Set<string>();
  /** Which way the pointer scrolls, at an edge of the window. */
  private edge: [number, number] = [0, 0];

  private phase: Phase = "waiting";
  private planning: PlanningEvent | null = null;
  /** Around the tiles that a move can end on. */
  private reach: Edge[] = [];
  private ended: EndedEvent | null = null;
  private recording: Recording | null = null;
  private playback: Playback | null = null;
  private shownStep = -1;

  private draft = NO_PLAN;
  private preview: Preview | null = null;
  private team = new Map<number, Preview>();
  private readonly plans = new Plans();
  private locked = false;
  private style: StyleName = "now";

  private tool: Tool = "move";
  private hover: Tile | null = null;
  /** Of the bar of steps in the panel, the one under the mouse. */
  private pointedStep: number | null = null;

  /** Changes of the draft that wait for the answer to the one before them. */
  private edits: Edit[] = [];
  private sending = false;
  /** Ready was pressed while one was on its way. The page would lock the plan without those after it. */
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
    move: () => this.choose("move"),
    aim: () => this.choose("aim"),
    clear: () => this.clear(),
    replay: () => this.toggleReplay(),
  };

  constructor(
    private readonly board: HTMLElement,
    private readonly panel: HTMLElement,
    slot: HTMLElement,
    private readonly push: Push,
  ) {
    const context = this.overlay.getContext("2d");
    if (!context) throw new Error("the browser has no 2d canvas");
    this.context = context;
    this.overlay.className = "board-overlay";

    board.append(this.canvas, this.overlay);
    this.stage = new Stage(
      this.canvas,
      () => this.requestDraw(),
      () => {
        // Nobody has seen the plans walked that the match began with.
        this.plans.restart();
        this.requestDraw();
      },
    );
    this.minimap = new Minimap(slot, ({ x, y }) => {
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
      this.showPointer();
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
    window.addEventListener("pointermove", this.onWindowPointerMove);
    document.documentElement.addEventListener(
      "pointerleave",
      this.onWindowPointerLeave,
    );
    window.__board = {
      tileCenter: (x, y) => this.tileCenter(x, y),
      isStill: () => !this.viewMoves,
      mateEnds: () =>
        Object.fromEntries(
          [...this.team].map(([id, { end }]) => [id, end.tile]),
        ),
      setStyle: (name) => this.setStyle(name),
      filledTiles: () => this.stage.filledTiles,
    };

    this.refresh();
    this.observer = new ResizeObserver(() => this.resize());
    for (const element of [board, panel, slot]) this.observer.observe(element);
  }

  destroy(): void {
    this.observer.disconnect();
    window.removeEventListener("keydown", this.onKeyDown);
    window.removeEventListener("keyup", this.onKeyUp);
    window.removeEventListener("blur", this.onBlur);
    window.removeEventListener("pointermove", this.onWindowPointerMove);
    document.documentElement.removeEventListener(
      "pointerleave",
      this.onWindowPointerLeave,
    );
    this.stage.destroy();
    this.minimap.remove();
    if (this.frame !== null) cancelAnimationFrame(this.frame);
    clearTimeout(this.probeTimer);
    delete window.__board;
  }

  setStyle(name: string | null): void {
    this.style = styleOf(name);
    this.requestDraw();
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
    this.reach = outerEdgesOf(event.reach);
    this.ended = null;
    this.playback = null;
    this.probe = null;
    this.draft = event.draft ?? NO_PLAN;
    this.preview = event.preview;
    this.team = new Map(event.team.map(({ id, preview }) => [id, preview]));
    this.locked = event.you !== null && event.ready.includes(event.you);
    // It is somebody who comes back that has a move already.
    this.tool = this.draft.move ? "aim" : "move";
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
    if (locked) this.edits = [];
    this.askProbe();
    this.refresh();
  }

  onAction(event: ActionEvent): void {
    this.phase = "action";
    this.edits = [];
    this.heldReady = null;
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
      this.showPointer();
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
    this.edge = [0, 0];
    this.steer();
  };

  /** Over a box of the page, it is there for what is in the box. */
  private readonly onWindowPointerMove = (event: PointerEvent): void => {
    const { clientX: x, clientY: y, target } = event;
    const onBox = target instanceof Element && target.closest("[data-hud]");
    const scrolls = !onBox && !this.dragging && document.hasFocus();
    const way = (at: number, end: number) =>
      Number(at >= end - SCROLL_EDGE) - Number(at < SCROLL_EDGE);
    this.scrollAtEdge(
      scrolls
        ? [way(x, window.innerWidth), way(y, window.innerHeight)]
        : [0, 0],
    );
  };

  private readonly onWindowPointerLeave = (): void => {
    this.scrollAtEdge([0, 0]);
  };

  private scrollAtEdge(edge: [number, number]): void {
    if (edge.join() === this.edge.join()) return;
    this.edge = edge;
    this.steer();
  }

  /** The keys and the pointer together are no faster than either. */
  private steer(): void {
    let [dx, dy] = this.edge;
    for (const key of this.scrolling) {
      dx += SCROLL_KEYS[key][0];
      dy += SCROLL_KEYS[key][1];
    }
    this.eye.steer(Math.sign(dx), Math.sign(dy));
    this.viewMoves = true;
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
    if (!this.canPlan()) return;
    this.edit({ tool: this.tool, tile });
    // At once, so that a second click is the aim though the server has not answered yet.
    this.tool = "aim";
    this.refresh();
  };

  private readonly onPanelClick = (event: MouseEvent): void => {
    const { target } = event;
    if (!(target instanceof Element)) return;
    const ready = target.closest<HTMLButtonElement>("#ready-button");
    if (ready && this.sending) {
      // LiveView listens on the window.
      event.stopPropagation();
      this.heldReady = ready;
      return;
    }
    const button = target.closest("button[data-command]:enabled");
    if (!(button instanceof HTMLButtonElement)) return;
    this.commands[button.dataset.command ?? ""]();
  };

  /** Shows where the character is after the step of the bar that the mouse is on. */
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

  private clear(): void {
    this.stopReplay();
    if (!this.canPlan()) return;
    this.edit({ tool: null });
    this.tool = "move";
    this.refresh();
  }

  private turnView(quarters: number): void {
    this.eye.setSide(this.eye.side + quarters);
    this.viewMoved();
  }

  /** What is under the mouse is another tile now. */
  private viewMoved(): void {
    if (this.mouse) this.setHover(this.tileAt(this.mouse));
    this.viewMoves = true;
    this.requestDraw();
  }

  private centreOnYou(gliding: boolean): void {
    // In an action phase, where the character is by now.
    const pawns = this.playback?.scene(performance.now()).pawns;
    const pawn = pawns?.find(({ you }) => you);
    const view = this.ended?.view ?? this.planning?.view;
    const own = view?.own.find(({ id }) => id === this.planning?.you);
    const tile = pawn?.at ?? own?.tile;
    if (!tile) return;
    const [x, y] = [tile[0] + 0.5, tile[1] + 0.5];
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

  private edit(edit: Edit): void {
    this.edits.push(edit);
    if (!this.sending) void this.sendEdits();
  }

  /** One at a time, because each builds on a draft that the server has taken. */
  private async sendEdits(): Promise<void> {
    const { epoch } = this;
    this.sending = true;
    for (let edit = this.edits.shift(); edit; edit = this.edits.shift()) {
      const { draft, reply } = await this.askFor("draft", edit);
      if (epoch !== this.epoch) return;

      // The next question waits until the mouse moves on. Asked now, it would be about an aim
      // at the tile that was just clicked to move to.
      this.probeNumber++;
      this.probe = null;
      if (reply.ok) {
        this.draft = draft;
        this.preview = reply.preview;
      } else {
        // The mouse is still where the same click would be refused again.
        if (edit.tool && edit.tile.join() === this.hover?.join()) {
          this.probe = { tile: edit.tile, reply };
        }
        // The plan is not what it was when Ready was pressed.
        this.heldReady = null;
        if (edit.tool === "move") {
          // The aims clicked after it were meant for where it would have ended.
          while (this.edits[0]?.tool === "aim") this.edits.shift();
          if (this.edits.length === 0) this.tool = "move";
        }
      }
      this.refresh();
    }
    this.sending = false;
    const ready = this.heldReady;
    this.heldReady = null;
    ready?.click();
  }

  /** A new move keeps the aim if the server takes the two together. */
  private async askFor(
    event: "draft" | "probe",
    edit: Edit,
  ): Promise<{ draft: Draft; reply: Reply }> {
    const draft = edit.tool
      ? { ...this.draft, [edit.tool]: edit.tile }
      : NO_PLAN;
    const reply = await this.ask(event, draft);
    const isRefused = !reply.ok && reply.reason !== NO_ANSWER.reason;
    if (!isRefused || edit.tool !== "move" || !draft.aim) {
      return { draft, reply };
    }
    const moveOnly = { ...draft, aim: null };
    return { draft: moveOnly, reply: await this.ask(event, moveOnly) };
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
    const { hover: tile, probeNumber, tool } = this;
    if (!tile || !this.canPlan()) return;

    this.probedAt = performance.now();
    const { reply } = await this.askFor("probe", { tool, tile });
    if (probeNumber !== this.probeNumber) return;
    this.probe = { tile, reply };
    this.refresh();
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
    this.showPointer();
    for (const tool of TOOLS) this.press(tool, tool === this.tool);
    this.press("replay", this.playback?.isReplay === true);
    this.requestDraw();
  }

  /** A cross where a click would do nothing. The last answer counts until the next one is there. */
  private showPointer(): void {
    const outside = this.mouse !== null && this.hover === null;
    const refused = this.probe?.reply.ok === false;
    const crossed = this.canPlan() && (outside || refused);
    this.canvas.style.cursor = crossed ? "not-allowed" : "default";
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

  private scene(now: number): Scene | null {
    if (this.playback) return this.playback.scene(now);
    if (!this.planning) return null;
    const { planning, hover, preview: own, probe, team, pointedStep } = this;
    const reach = this.tool === "move" && this.canPlan() ? this.reach : [];
    const plans =
      this.phase === "planning"
        ? { own, probe, team, step: pointedStep, reach }
        : null;
    const view = this.ended?.view ?? planning.view;
    return this.plans.scene({ planning, view, plans, hover }, now);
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

    const plain = this.scene(now);
    if (!plain) return;
    const layer = this.canPlan() ? this.tool : null;
    const scene = dress(plain, this.style, {
      layer,
      reach: layer === "move" ? (this.planning?.reach ?? []) : [],
      refused: this.probe?.reply.ok === false,
    });
    this.viewMoves = false;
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
    const top = this.panel.getBoundingClientRect().top;
    const bottom = this.board.getBoundingClientRect().bottom;
    this.eye.setArea({ width, height, covered: bottom - top });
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
