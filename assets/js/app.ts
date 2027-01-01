import { Socket } from "phoenix";
import { LiveSocket } from "phoenix_live_view";
import { Board } from "./board/hook";

const csrfToken = document
  .querySelector("meta[name='csrf-token']")
  ?.getAttribute("content");

const liveSocket = new LiveSocket("/live", Socket, {
  hooks: { Board },
  params: { _csrf_token: csrfToken },
});

liveSocket.connect();
