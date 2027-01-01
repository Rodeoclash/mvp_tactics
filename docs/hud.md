# The panel of a match

The lower part of the screen is HTML of the page: `TacticsWeb.Panel`, drawn by `RoomLive`. The board above it is the canvas hook's. This file says what the two tell each other for the panel. The events between the room, the page, and the hook are in [wire.md](wire.md).

## Who owns what

| State | Owner | Why |
| --- | --- | --- |
| The draft that the server took, its preview, the last refusal | The page | They pass through it. Dots, orders, and costs are drawn from them |
| Health, squad, who is ready, clock, turn, outcome | The page | The room sends them |
| The chosen action, the tile under the mouse, the replay, the camera | The hook | They must react at once, and nobody else needs them |
| Orders that wait for an answer | The hook | Each order builds on a draft that the server took, so they go one at a time |

## From the panel to the hook

The hook listens on `#panel`. No event of LiveView is involved, so nothing waits for the server.

| In the HTML | What the hook does |
| --- | --- |
| A click on `button[data-command]` | Runs the command: `move`, `narrow`, `medium`, `wide`, `shot`, `face` (chosen for the next click on a tile), `wait`, `hold`, `undo`, `clear` (sent as a `draft` at once), `view-left`, `view-right`, `centre`, `replay` |
| A key in `button[data-keys]` (names in lower case, with a space between two) | Presses that button. So a key works only while its button is there and enabled, and the keys are written in one place |
| The mouse on `[data-step]` | Shows on the board where the character is after that step |

Keys without a button are the hook's: `W` `A` `S` `D`, the arrows, and `Esc`.

Ready, the list of keys, and the way back to the lobby are ordinary `phx-click`s of the page. If orders still wait for their turn to be sent, the hook keeps a click on `#ready-button` from the page and repeats it once the server has taken them all. It drops the click if one of them is refused, or if the time runs out.

## From the hook to the panel

- `aria-pressed` of the six choices and of `replay` is set by the hook. The page marks it with `JS.ignore_attributes`, so a patch leaves it alone. That of `hold` and Ready is the page's.
- `move` is chosen when nothing else is. A choice is for one click. If the server refuses that order, it is chosen again.

## From the page to the hook

- A refused `draft` or `probe` is answered with `{ok: false, reason, text}`. `text` is the reason in words, for the mark on the board. The page shows that of a `draft` in the panel until the next order is taken or the player presses Ready.
- `locked`, as in wire.md.

## For the browser tests

`#board` has `data-phase`, `data-turn`, and `data-playing-step`. `window.__board.tileCenter(x, y)` says where a tile is on the page, and `window.__board.isStill()` whether the view has come to rest, so that the tile stays there. A step lasts half a second, and an `expect` of Playwright looks no more often than that, so never wait for a single step while the clock of the page runs. The dots are `#dots [data-state]` with `left`, `spent`, and `upkeep`, and `#bank [data-state]` with `banked` and `banked-spent`.
