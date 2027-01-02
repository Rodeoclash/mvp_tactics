# The screen of a match

The board is the canvas hook's, and fills the window. Three boxes of HTML float over it: `TacticsWeb.Panel`, drawn by `RoomLive`. This file says what the page and the hook tell each other for them. The events between the room, the page, and the hook are in [wire.md](wire.md).

## The boxes

| Where | Element | What it holds |
| --- | --- | --- |
| Top left | `#round` | The phase as a shape (`#phase`: two bars while planning, a triangle while a turn plays, a square after the match), the turn of the turns that there are, the seconds left to plan, and the winner at the end, in the colour of the squad that won |
| Top right | `#squad` | The name of the squad in its colour, and everybody of it, bots and the player included: a ring while planning, a tick when ready, a cross when dead, and the health and the gun. Under them the small map, in `#minimap-slot` |
| Bottom centre | `#panel` | The character: a hand with a picture of the gun, the other hand, empty, the health, the steps of the turn, and the buttons |

- `#panel` is the box itself, so the hook can measure what it covers. It holds every button, and the steps.
- Every box that floats over the board has `data-hud`, the list of keys too. The view does not scroll by the edge of the window while the pointer is over one.
- The name and the numbers of the gun are in `#gun-tooltip`, which CSS shows while the pointer is on the hand. It stands out over the top of `#panel`, and takes no clicks from the board.
- A state is a shape, a colour, or the pointer of the mouse. No text says it: not what the plan is, not why a click is refused, not whom the turn waits for. Text is for names, labels, and numbers. The colours of the steps are explained in the list of keys.
- The colour of a squad is `--squad-a` to `--squad-d` in `app.css`, the table in section 6 of [wire.md](wire.md). An element with `data-side` has that of its squad as `--side`. It is not a `style` attribute, because the security policy of the pages refuses those.
- Buttons for what is to come (Grenade, Reload, Crouch, Use, Inventory) are there and disabled. They have no key and no `data-command`.

## Who owns what

| State | Owner | Why |
| --- | --- | --- |
| The draft that the server took, and its preview | The page | They pass through it. The bar of steps is drawn from them |
| Health, guns, squad, who is ready, phase, turn, seconds left, outcome | The page | The room sends them |
| Whether Move or Aim is chosen, the tile under the mouse and whether a click on it is refused, the replay, the camera and what scrolls it, the small map | The hook | They must react at once, and nobody else needs them |
| Changes of the plan that wait for an answer | The hook | Each builds on a draft that the server took, so they go one at a time |

## Choosing a move and an aim

- Move is chosen as a planning phase begins, and after Clear. A click on a tile sends the draft with that move, and Aim is chosen from then on. So a second click is the aim, though the server may not have answered yet.
- A move without an aim aims ahead. The rules choose the tile.
- Aim stays chosen after a click: another click replaces the aim.
- A new move keeps the aim. If the server refuses the two together, the hook sends the move alone. Probes do the same.
- If the server refuses a move, Move is chosen again, and aims that were clicked after it are dropped. The plan before it stands.
- Right click and `Esc` go back to Move. They take nothing back.
- Which of the two is chosen also says what the board shows: the reach and the way for Move, the cones and the end of the way for Aim, and the way and the cones once the plan is locked.
- While Aim is chosen, the cone in the answer to a probe is shown around the tile under the mouse. That tile is grey if the cone has no tiles. With Move chosen it is grey if the move would be cut short, and the tile where it would end is bright.
- A plan without a move and an aim keeps a cone that is up. The bar of steps is armed from its first cell then.

## From the boxes to the hook

The hook listens on `#panel`. No event of LiveView is involved, so nothing waits for the server.

| In the HTML | What the hook does |
| --- | --- |
| A click on `button[data-command]` | Runs the command: `move`, `aim` (chosen for the clicks on tiles), `clear` (sent as a `draft` at once), `view-left`, `view-right`, `centre`, `replay` |
| A key in `button[data-keys]` (names in lower case, with a space between two) | Presses that button. So a key works only while its button is there and enabled, and the keys are written in one place |
| The mouse on `[data-step]` | Shows on the board where the character is after that step |

Keys without a button are the hook's: `W` `A` `S` `D`, the arrows, and `Esc`. So is scrolling by the edge of the window, which the hook tests with `closest("[data-hud]")`.

Ready, the list of keys, and the way back to the lobby are ordinary `phx-click`s of the page. Ready is there in every phase but the last, and disabled when there is nothing to lock. After the match the button of the lobby stands in its place. While a change of the plan is on its way or waits for its turn, the hook keeps a click on `#ready-button` from the page, and repeats it once the server has taken them all. It drops the click if one of them is refused, or if the time runs out.

## From the hook to the boxes

- `aria-pressed` of `move`, `aim`, and `replay` is set by the hook. The page marks it with `JS.ignore_attributes`, so a patch leaves it alone. That of Ready is the page's.
- `#minimap-slot` has `phx-update="ignore"`, and its size in `app.css` (200 x 134). The hook puts a canvas into it, which fills it. It is there in every phase of a match.
- `data-playing-step` on `#board` outlines that step in the bar. CSS alone does it.
- A tile that the server refuses gives the canvas `cursor: not-allowed`. The CSS of the page sets no pointer there.

## From the page to the hook

`locked`, as in wire.md.

When the connection is gone, LiveView puts `phx-error` on the page, and the boxes fade.

## For the browser tests

The lobby has one column for each squad of the room, in `#squads`: `#side-<squad>` with its members and bots, and in it `#join-<squad>`, `#add-bot-<squad>`, and `#remove-bot-<id>`. Players without a squad are in `#side-none`, below the columns, and the hostiles in `#side-hostile`.

`#board` has `data-phase`, `data-turn`, and `data-playing-step`. `window.__board.tileCenter(x, y)` says where a tile is on the page, and `window.__board.isStill()` whether the view has come to rest, so that the tile stays there; ghosts may still walk. `window.__board.mateEnds()` has the tile where the plan of each teammate ends, bots included. A step lasts half a second, and an `expect` of Playwright looks no more often than that, so never wait for a single step while the clock of the page runs.

The bar is `#steps li`, one for each step, with `move`, `open`, `arm`, `armed`, or `idle` as `data-state`. `data-move` and `data-aim` of `#panel` have the tiles of the plan that the server took, as `x,y`, and are not there without one. That the plan is locked is `aria-pressed` of `#ready-button`, and the state of a member is `data-state` of `#member-<id>`: `planning`, `ready`, `dead`, or none while a turn plays.
