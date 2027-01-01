// What is on the board besides the scene: the tools, the messages, and the step strip.

import { MAP_HEIGHT } from "./minimap";

export type Command =
  | "go"
  | "sprint"
  | "narrow"
  | "medium"
  | "wide"
  | "shot"
  | "face"
  | "wait"
  | "undo"
  | "clear"
  | "hold"
  | "replay"
  | "help";

/** What changes how the board is looked at. These have keys and no buttons. */
export type ViewCommand = "turn-left" | "turn-right" | "centre";

const VIEW_KEYS: Record<string, ViewCommand> = {
  q: "turn-left",
  e: "turn-right",
  " ": "centre",
};

const VIEW_HELP = [
  "Wheel: zoom",
  "Arrows, or drag with the right or middle button: scroll",
  "Q, E: turn the view",
  "Space: back to your character",
];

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
  {
    command: "face",
    keys: ["t"],
    label: "Face",
    help: "turn on the spot towards a tile",
  },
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

export function commandForKey(key: string): Command | ViewCommand | undefined {
  const name = key.toLowerCase();
  return (
    COMMANDS.find(({ keys }) => keys.includes(name))?.command ?? VIEW_KEYS[name]
  );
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

/** Height of the strip, as in css/app.css. */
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

    this.help.append(...VIEW_HELP.map((text) => element("li", "", text)));

    this.strip.addEventListener("mouseover", ({ target }) => {
      const cell = target instanceof Element && target.closest("[data-step]");
      const step = cell instanceof HTMLElement ? cell.dataset.step : undefined;
      onPointAtStep(step === undefined ? null : Number(step));
    });
    this.strip.addEventListener("mouseleave", () => onPointAtStep(null));

    board.append(this.top, this.message, this.help, this.strip);
  }

  /** The heights that the view has to stay clear of. */
  margins(): { top: number; bottom: number } {
    return { top: this.top.offsetHeight, bottom: STRIP_HEIGHT };
  }

  /** Puts what hangs below the tools there. They wrap on a narrow board. */
  layOut(): void {
    const below = `${this.top.offsetHeight}px`;
    this.message.style.top = below;
    this.help.style.top = `${this.top.offsetHeight + MAP_HEIGHT + 6}px`;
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
    const left = `${cell.points} pts · bank ${cell.bank}`;
    node.append(element("div", "", left));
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
