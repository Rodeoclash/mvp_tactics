import { ViewHook } from "phoenix_live_view";
import { BoardClient } from "./client";

/** Ties the board to the LiveView, by docs/wire.md, section 3, and docs/hud.md. */
export class Board extends ViewHook {
  private client?: BoardClient;

  mounted(): void {
    const panel = document.getElementById("panel");
    if (!panel) throw new Error("the page has no panel");
    const slot = document.getElementById("minimap-slot");
    if (!slot) throw new Error("the page has no place for the small map");
    const client = new BoardClient(this.el, panel, slot, (event, draft) =>
      this.pushEvent(event, draft),
    );
    this.client = client;
    client.setStyle(new URLSearchParams(location.search).get("style"));
    this.handleEvent("planning", (event) => client.onPlanning(event));
    this.handleEvent("team_draft", (event) => client.onTeamDraft(event));
    this.handleEvent("locked", (event) => client.onLocked(event));
    this.handleEvent("action", (event) => client.onAction(event));
    this.handleEvent("ended", (event) => client.onEnded(event));
  }

  updated(): void {
    this.client?.mirror();
  }

  destroyed(): void {
    this.client?.destroy();
  }
}
