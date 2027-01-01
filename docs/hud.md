# The panel and the clock of a match

The lower part of the screen is HTML of the page, and so is the clock at the top: `TacticsWeb.Panel`, drawn by `RoomLive`. The board between them is the canvas hook's. This file says what the two tell each other for the panel. The events between the room, the page, and the hook are in [wire.md](wire.md).

## Who owns what

| State | Owner | Why |
| --- | --- | --- |
| The draft that the server took, its preview, the last refusal | The page | They pass through it. The words of the plan and the bar of steps are drawn from them |
| Health, guns, squad, who is ready, clock, turn, outcome | The page | The room sends them |
| Whether Move or Aim is chosen, the tile under the mouse, the replay, the camera | The hook | They must react at once, and nobody else needs them |
| Changes of the plan that wait for an answer | The hook | Each builds on a draft that the server took, so they go one at a time |

## Choosing a move and an aim

- Move is chosen as a planning phase begins, and after Clear. A click on a tile sends the draft with that move, and Aim is chosen from then on. So a second click is the aim, though the server may not have answered yet.
- Aim stays chosen after a click: another click replaces the aim.
- A new move keeps the aim. If the server refuses the two together, the hook sends the move alone. Probes do the same.
- If the server refuses a move, Move is chosen again, and aims that were clicked after it are dropped.
- Right click and `Esc` go back to Move. They take nothing back.
- A plan without a move and an aim keeps a cone that is up. The panel says "Holding your aim".

## From the panel to the hook

The hook listens on `#panel`. No event of LiveView is involved, so nothing waits for the server.

| In the HTML | What the hook does |
| --- | --- |
| A click on `button[data-command]` | Runs the command: `move`, `aim` (chosen for the clicks on tiles), `clear` (sent as a `draft` at once), `view-left`, `view-right`, `centre`, `replay` |
| A key in `button[data-keys]` (names in lower case, with a space between two) | Presses that button. So a key works only while its button is there and enabled, and the keys are written in one place |
| The mouse on `[data-step]` | Shows on the board where the character is after that step |

Keys without a button are the hook's: `W` `A` `S` `D`, the arrows, and `Esc`.

Ready, the list of keys, and the way back to the lobby are ordinary `phx-click`s of the page. While a change of the plan is on its way or waits for its turn, the hook keeps a click on `#ready-button` from the page, and repeats it once the server has taken them all. It drops the click if one of them is refused, or if the time runs out.

## From the hook to the panel

`aria-pressed` of `move`, `aim`, and `replay` is set by the hook. The page marks it with `JS.ignore_attributes`, so a patch leaves it alone. That of Ready is the page's.

## From the page to the hook

- A refused `draft` or `probe` is answered with `{ok: false, reason, text}`. `text` is the reason in words, for the mark on the board. The page shows that of a `draft` in the panel until the next one is taken or the player presses Ready.
- `locked`, as in wire.md.

## For the browser tests

`#board` has `data-phase`, `data-turn`, and `data-playing-step`. `window.__board.tileCenter(x, y)` says where a tile is on the page, and `window.__board.isStill()` whether the view has come to rest, so that the tile stays there; ghosts may still walk. `window.__board.mateEnds()` has the tile where the plan of each teammate ends. A step lasts half a second, and an `expect` of Playwright looks no more often than that, so never wait for a single step while the clock of the page runs.

The bar is `#steps li`, one for each step, with `move`, `open`, `arm`, `armed`, or `idle` as `data-state`. The plan in words is `#plan-words`.
