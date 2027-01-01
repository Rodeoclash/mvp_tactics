import { ViewHook } from "phoenix_live_view";
import { BoardClient } from "./client";

/** Ties the board to the LiveView, by docs/wire.md, section 3. */
export class Board extends ViewHook {
  private client?: BoardClient;

  mounted(): void {
    const client = new BoardClient(this.el, (event, draft) =>
      this.pushEvent(event, draft),
    );
    this.client = client;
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
