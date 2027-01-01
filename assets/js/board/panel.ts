// What is on the board besides the canvas: the tools, the messages, and the step strip.

export type Command =
  | "go"
  | "sprint"
  | "narrow"
  | "medium"
  | "wide"
  | "shot"
  | "wait"
  | "undo"
  | "clear"
  | "hold"
  | "replay"
  | "help";

const COMMANDS: {
  command: Command;
  keys: string[];
  label: string;
  help: string;
}[] = [
  { command: "go", keys: ["g"], label: "Go", help: "walk to a tile" },
  {
    command: "sprint",
    keys: ["s"],
    label: "Sprint",
    help: "go, two tiles a step for each banked point",
  },
  {
    command: "narrow",
    keys: ["1"],
    label: "Narrow",
    help: "overwatch towards a tile, narrow cone",
  },
  {
    command: "medium",
    keys: ["2"],
    label: "Medium",
    help: "overwatch, medium cone",
  },
  { command: "wide", keys: ["3"], label: "Wide", help: "overwatch, wide cone" },
  { command: "shot", keys: ["f"], label: "Shot", help: "fire once at a tile" },
  { command: "wait", keys: ["w"], label: "Wait", help: "wait one step" },
  {
    command: "undo",
    keys: ["z", "backspace"],
    label: "Undo",
    help: "take back the last order (or Backspace)",
  },
  { command: "clear", keys: ["c"], label: "Clear", help: "drop all orders" },
  {
    command: "hold",
    keys: ["k"],
    label: "Hold",
    help: "keep the cone that is up, or not",
  },
  {
    command: "replay",
    keys: ["v"],
    label: "Replay",
    help: "play the last action phase again, or stop",
  },
  {
    command: "help",
    keys: ["h"],
    label: "Keys",
    help: "show or hide this list",
  },
];

export function commandForKey(key: string): Command | undefined {
  return COMMANDS.find(({ keys }) => keys.includes(key.toLowerCase()))?.command;
}

export interface ButtonState {
  active?: boolean;
  disabled?: boolean;
  hidden?: boolean;
  label?: string;
}

export interface StripCell {
  step: number;
  action: string;
  /** Number of the order it belongs to, from 1. */
  order: number | null;
  /** Comes from the order under the mouse, which is not given yet. */
  tentative: boolean;
  points: number | null;
  bank: number | null;
  /** One entry for each cone of the strip: not there, not armed yet, or armed. */
  cones: (null | { label: string; armed: boolean })[];
  playing: boolean;
}

export interface Strip {
  start: string[];
  cells: StripCell[];
  end: string[];
}

export interface PanelState {
  buttons: Partial<Record<Command, ButtonState>>;
  message: string;
  tone: "plain" | "refused" | "outcome";
  strip: Strip | null;
}

const STYLE = `
#board { position: relative; overflow: hidden; min-height: 480px; user-select: none;
  background: #14171c; color: #e6e6e6; font: 12px/1.3 system-ui, sans-serif; }
#board canvas { position: absolute; inset: 0; display: block; }
#board .board-top { position: absolute; top: 0; left: 0; right: 0; padding: 6px;
  display: flex; flex-wrap: wrap; gap: 4px; }
#board button { font: inherit; color: inherit; background: #2b2f37; cursor: pointer;
  border: 1px solid #59606c; border-radius: 3px; padding: 4px 8px; }
#board button.active { background: #ffe14d; color: #000; }
#board button:disabled { opacity: .4; cursor: default; }
#board [hidden] { display: none; }
#board .board-message { position: absolute; left: 6px; max-width: 30%; padding: 4px 8px;
  background: #000a; pointer-events: none; }
#board .board-message:empty { display: none; }
#board .board-message.refused { background: #a3262a; }
#board .board-message.outcome { font-size: 22px; background: #2f6b3a; }
#board .board-help { position: absolute; right: 6px; margin: 0; padding: 6px 10px;
  background: #000c; pointer-events: none; list-style: none; }
#board .board-strip { position: absolute; left: 0; right: 0; bottom: 0; height: 112px;
  box-sizing: border-box; padding: 4px 6px; display: flex; gap: 3px; background: #1c2027; }
#board .board-strip > div { flex: 1 1 0; min-width: 0; padding: 3px 5px; overflow: hidden;
  border: 2px solid #3a404a; border-radius: 3px; white-space: nowrap; }
#board .board-strip > .cell { background: #2b2f37; }
#board .board-strip > .cell:hover { border-color: #ffe14d; }
#board .board-strip > .filler { opacity: .55; }
#board .board-strip > .tentative { border-style: dashed; border-color: #b9c0cc; }
#board .board-strip > .playing { border-color: #fff; background: #4a5262; }
#board .board-strip .action { font-weight: bold; }
#board .board-strip .cone { height: 14px; margin-top: 2px; padding: 0 3px; font-size: 11px; }
#board .board-strip .cone.dark { background: #4d4420; color: #a89a5c; }
#board .board-strip .cone.armed { background: #ffe14d; color: #000; }
`;

/** Height of the strip, as in the style above. */
const STRIP_HEIGHT = 112;

export class Panel {
  private readonly buttons = new Map<Command, HTMLButtonElement>();
  private readonly top = element("div", "board-top");
  private readonly message = element("div", "board-message");
  private readonly help = element("ul", "board-help");
  private readonly strip = element("div", "board-strip");

  constructor(
    board: HTMLElement,
    onCommand: (command: Command) => void,
    onPointAtStep: (step: number | null) => void,
  ) {
    const style = document.createElement("style");
    style.textContent = STYLE;

    for (const { command, keys, label, help } of COMMANDS) {
      const button = document.createElement("button");
      button.type = "button";
      button.dataset.command = command;
      button.title = help;
      // A button that had the focus would be pressed again by Enter, the key for Ready.
      button.addEventListener("mousedown", (event) => event.preventDefault());
      button.addEventListener("click", () => onCommand(command));
      this.buttons.set(command, button);
      this.top.append(button);

      const key = keys[0].toUpperCase();
      this.help.append(element("li", "", `${key}: ${label}, ${help}`));
    }

    this.strip.addEventListener("mouseover", ({ target }) => {
      const cell = target instanceof Element && target.closest("[data-step]");
      const step = cell instanceof HTMLElement ? cell.dataset.step : undefined;
      onPointAtStep(step === undefined ? null : Number(step));
    });
    this.strip.addEventListener("mouseleave", () => onPointAtStep(null));

    board.append(style, this.top, this.message, this.help, this.strip);
  }

  /** The heights that the map has to stay clear of. */
  margins(): { top: number; bottom: number } {
    return { top: this.top.offsetHeight, bottom: STRIP_HEIGHT };
  }

  /** Puts what hangs below the tools there. They wrap on a narrow board. */
  layOut(): void {
    const below = `${this.top.offsetHeight}px`;
    this.message.style.top = below;
    this.help.style.top = below;
  }

  toggleHelp(): void {
    this.help.hidden = !this.help.hidden;
  }

  show(state: PanelState): void {
    for (const { command, keys, label } of COMMANDS) {
      const button = this.buttons.get(command);
      if (!button) continue;
      const look = state.buttons[command] ?? {};
      button.textContent = `${look.label ?? label} [${keys[0].toUpperCase()}]`;
      button.classList.toggle("active", look.active ?? false);
      button.disabled = look.disabled ?? false;
      button.hidden = look.hidden ?? false;
    }

    this.message.textContent = state.message;
    this.message.className = `board-message ${state.tone}`;
    this.showStrip(state.strip);
  }

  private showStrip(strip: Strip | null): void {
    if (!strip) {
      this.strip.replaceChildren();
      return;
    }
    this.strip.replaceChildren(
      lines(strip.start),
      ...strip.cells.map(cellElement),
      lines(strip.end),
    );
  }
}

function cellElement(cell: StripCell): HTMLElement {
  const node = element("div", "cell");
  node.dataset.step = String(cell.step);
  node.classList.toggle("tentative", cell.tentative);
  node.classList.toggle("playing", cell.playing);
  node.classList.toggle("filler", cell.order === null && !cell.playing);

  const order = cell.order === null ? "" : ` · order ${cell.order}`;
  node.append(
    element("div", "", `${cell.step}${order}`),
    element("div", "action", cell.action),
  );
  if (cell.points !== null) {
    const bank = cell.bank ? ` · bank ${cell.bank}` : "";
    node.append(element("div", "", `${cell.points} pts${bank}`));
  }
  for (const cone of cell.cones) {
    const look = cone ? `cone ${cone.armed ? "armed" : "dark"}` : "cone";
    node.append(element("div", look, cone?.label));
  }
  return node;
}

function lines(texts: string[]): HTMLElement {
  const node = element("div");
  node.append(...texts.map((text) => element("div", "", text)));
  return node;
}

function element(tag: string, className = "", text = ""): HTMLElement {
  const node = document.createElement(tag);
  node.className = className;
  node.textContent = text;
  return node;
}
