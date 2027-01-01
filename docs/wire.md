# Interfaces between the rooms, the pages, and the canvas

This file fixes what crosses each boundary. Build to it. If something does not fit, say so in your report instead of changing it quietly; when it does change, change it here in the same commit.

The shapes of a draft, a preview, a view, and a step view are those of `Tactics.Sim` (`@type`s in `lib/tactics/sim.ex`). They are repeated in section 3 for whoever writes the client.

## 1. `Tactics.Rooms`, called by the pages

A player is known by a `token`: a random string kept in the browser's session, so that a reload gives the place back. One token is one player in a room; a second connection with the same token takes over from the first.

```elixir
create() :: {:ok, room_id}
join(room_id, token, name, pid) :: {:ok, snapshot} | {:error, :not_found | :full | :match_running}
act(room_id, token, action) :: :ok | {:ok, reply} | {:error, reason}
```

`join/4` makes `pid` the connection of that player. The room monitors it, and sends it every message of section 2. `{:error, :match_running}` is for somebody new while a match runs; a player of the match always gets back in. `snapshot` is the `lobby` or the messages needed to catch up (the room may also just send them to `pid` right after `{:ok, ...}`; say which in the moduledoc).

Actions:

| Action | When | Reply |
| --- | --- | --- |
| `{:side, :a \| :b}` | lobby | `:ok`, or `{:error, :full}` |
| `{:ready, boolean}` | lobby: ready to start. Planning: the plan is locked in | `:ok` |
| `{:add_hostile, :sentry \| :patrol \| :hunter}` | lobby | `:ok`, or `{:error, :full}` |
| `{:remove_hostile, char_id}` | lobby | `:ok` |
| `{:draft, draft}` | planning, not ready, alive | `{:ok, preview}`, or `{:error, reason}` with the reason of `Tactics.Sim.plan/3`. The draft before it stands |
| `{:probe, draft}` | planning, alive | the same, but nothing is kept and nobody else is told |
| `:leave` | always | `:ok` |

Anything at the wrong time is `{:error, :not_now}`.

## 2. Messages from a room to a player's `pid`

All are `{:room, event, payload}`. A room sends to each player separately, and a payload holds only what that player's squad may know. Never use PubSub for these.

| Event | Payload | When |
| --- | --- | --- |
| `:lobby` | `%{room_id, you: token's player id, players: [%{id, name, side: :a \| :b \| nil, ready, connected}], hostiles: [%{id, kind}], can_start: boolean, last_outcome: nil \| :draw \| {:won, side}}` | on join in the lobby, and whenever it changes |
| `:planning` | `%{turn, max_turns, max_health, constants, you: char_id \| nil, alive: boolean, names: %{char_id => label}, view, draft, preview, team: [%{id, preview}], ready: [char_id], seconds_left: integer \| nil}` | as each planning phase begins, and on a join during one |
| `:team_draft` | `%{id, preview}` | a teammate's draft changed |
| `:ready` | `%{ready: [char_id]}` | somebody of the squad pressed or took back Ready |
| `:action` | `%{turn, names, steps: [step_view], step_ms}` | as each action phase begins, and on a join during one, after the `:planning` of that turn |
| `:ended` | `%{outcome: :draw \| {:won, side}, view}` | after the last action phase. A `:lobby` follows |
| `:replaced` | `%{}` | to the old connection, when a second one with the same token takes over. Nothing follows. The page handles it, not the hook |

- `you` is nil for nobody; a player without a side cannot be in a match. `alive: false` means a dead player who watches.
- `names` labels every character the squad may see: the names of players, and `H<id>` for hostiles.
- `draft` and `preview` are the player's own, as the room holds them: an empty draft (`%{"hold" => <whether a cone is up and can be paid for>, "orders" => []}`) as a turn begins.
- `team` has the previews of the living teammates, never of anybody else.
- `seconds_left` is nil when `planning_seconds` is 0, and on a join during an action phase. The `:planning` sent then has the view that the turn began with.
- `max_health` is the constant `health`.
- `constants` is `%{steps_per_turn, points_per_turn, sight_arc_deg, weapon_range, sight_range, face_points, cone_narrow_setup, cone_medium_setup, cone_wide_setup}`, for labels only. The hook works out nothing from them.
- Hostiles get their numbers, and with them their posts, in an order that follows from the seed of the match, so an `H<id>` cannot be matched to the list in the lobby.
- `names` of an `:action` labels the characters in its steps. Merge it into the names of the `:planning`.
- The room waits `length(steps) * step_ms` plus a short pause before the next `:planning`.
- The view in `:planning` is the state after the turn before, so the client can lay the playback to rest there.

## 3. The canvas hook

The room page is a LiveView. It renders the lobby, and in a match the panel (`docs/hud.md`) as HTML. Everything on the board is the hook's: the board, hit chances, and playback.

The hook is named `Board`, on an element with `id="board"` and `phx-update="ignore"`.

### 3.1 From the server to the hook (`push_event`)

| Event | Payload |
| --- | --- |
| `planning` | the `:planning` payload of section 2, as JSON (`names` keyed by the id as a string) |
| `team_draft` | `{id, preview}` |
| `action` | `{turn, names, steps, step_ms}`, where `names` adds to those of `planning` |
| `ended` | `{outcome: "draw" \| "a" \| "b" \| "hostile", view}` |

### 3.2 From the hook to the server (`pushEvent`, each with a reply)

| Event | Payload | Reply |
| --- | --- | --- |
| `draft` | `{hold, orders}` | `{ok: true, preview}` or `{ok: false, reason, text}`, where `text` is the reason in words |
| `probe` | `{hold, orders}` | the same |

Ready is a button of the page, not of the hook. The hook must stop sending drafts once the page says the plan is locked; the page tells it with `push_event("locked", {locked: boolean})`.

The hook works out nothing. It keeps the orders that the player has given, sends them, and draws the preview that comes back. To show what a click would do, it sends a probe of the orders plus the one under the cursor.

The page sees every draft and its preview go by, and draws the points and the orders from the preview. What the page and the hook tell each other for the panel is in `docs/hud.md`.

### 3.25 Changes for build 4 (FIXED before the work is split; it replaces what section 3.3 says of drafts, previews, `own`, and step views)

A plan is one move and one aim (SPEC.md 2.1 to 3.3). Whoever changes the rules folds this into sections 1 to 3.3 and deletes it.

Lobby:

- A new action of a room, `{:gun, gun_id}`, in the lobby: `:ok`, or `{:error, :no_such_gun}`. Each entry of `players` in `:lobby` gains `gun: gun_id`, and the payload gains `guns: [gun]`. Each entry of `hostiles` gains `gun`.
- A `gun` is `{id: "shotgun"|"smg"|"rifle", name, cone: "narrow"|"medium"|"wide", range, arm, cycle, damage}`.

Draft, in `draft` and `probe`:

```
{move: [x, y] | null, aim: [x, y] | null}
```

Both null keeps a cone that is up. A move that is too long or cannot be walked to its end is cut short, never refused. An aim beyond the range of the gun is refused.

Preview:

```
{start: {tile, facing},
 gun: gun,
 move: null | {path: [tile],           // the tiles entered, in order
               steps: int,             // steps that it takes, with doors
               complete: boolean},     // false = cut short
 steps: [{step: 1..steps_per_turn,
          action: "move"|"open"|"arm"|"armed"|"idle",
          tile, facing}],              // after the step; one entry for every step of the turn
 cone: null | {target, tiles: [tile],  // from where the plan leaves the character
               from_step: int,         // first step in which it is armed; more than steps_per_turn = only in a later turn
               kept: boolean},         // true = the one that was up before, untouched
 shots: int,                           // how often the cone could fire in this turn at most
 end: {tile, facing,
       sees: [tile],
       chances: [[x, y, pct]]}}        // of this gun from there at a target that stands; only tiles in the cone
```

Reasons for a refusal: `no_such_character`, `dead`, `invalid_draft`, `outside_map`, `not_walkable`, `no_path`, `own_tile` (an aim at one's own tile), `out_of_range`, `not_now`.

View: each entry of `own` is `{id, tile, facing, health, alive, gun: gun_id, cone: null | {target, tiles, armed: boolean}}`. Each entry of `enemies` and `ghosts` gains `gun: gun_id`. `points`, `bank`, and `width` are gone everywhere.

Step view: each entry of `own` is `{id, tile, facing, health, alive, gun, cone, did: "move"|"open"|"arm"|"armed"|"idle", path: [tile] (0 or 1 tile), stopped: boolean}`. `enemies` gain `gun`. Each entry of `shots` gains `gun: gun_id | null` (null if the shooter was not seen). There is no action `sprint`, `wait`, `face`, `overwatch`, or `shot` any more.

`constants` of `:planning` is `{steps_per_turn, move_max, sight_arc_deg, sight_range}`, and `:planning` gains `guns: [gun]`.

Demos have `format` 2, and hold the gun of every character in the setup.

### 3.3 Shapes

Tiles are `[x, y]`, from the top left, from 0, until a map has a second level. A `facing` is a direction `[dx, dy]`, each of -1, 0, and 1, and never both 0.

Draft:

```
{hold: boolean, orders: [
  ["go", [x,y]] | ["wait"] | ["face", [x,y]] |
  ["overwatch", [x,y], "narrow"|"medium"|"wide"] | ["shot", [x,y]]]}
```

`["wait"]` is one step. `["face", [x,y]]` turns towards that tile, and the server picks the nearest of the 8 directions. `go` is cut short, never refused, when steps or points run out. It spends banked points by itself (SPEC.md 2.3): its first steps with two more tiles of its way ahead take one each and cover both, until the bank is empty. Any other order, `sprint` among them, is `invalid_draft`. In a preview and in a step view, a step that was planned to cover two tiles has the action `"sprint"`; `path` has those that were entered.

Preview:

```
{start: {tile, facing, points, bank},  // points after the upkeep
 upkeep: int,
 steps: [{step: 1.., action: "move"|"open"|"sprint"|"wait"|"face"|"overwatch"|"shot",
          target: tile|null,           // of a cone, a shot, or a turn
          width: w|null,
          order: index from 0 | null,  // null = a wait that fills the turn
          tile, facing, points, bank,  // after the step
          path: [tile],                // 0 to 2 tiles entered
          hit_pct: int|null}],         // shots only
 orders: [{steps: int, complete: boolean}],   // false = the walk was cut short
 banks: int,                           // what the turn would bank
 cones: [{target, width, from_step, to_step, tiles: [tile]}],
 end: {tile, facing,                   // where and how the orders leave the character
       sees: [tile],                   // from there, by the layout and the doors that the squad knows
       chances: [[x, y, pct]]}}        // from there, at a target that stands
```

`chances` has only tiles in the arc. To shoot at another one, the character has to turn first.

`from_step` is one more than the steps of a turn when a cone is armed only for the next turn. `to_step` is null when the cone is still up as the turn ends.

Reasons for a refusal: `no_such_character`, `dead`, `invalid_draft`, `no_cone`, `not_enough_points`, `no_steps_left`, `outside_map`, `not_walkable`, `no_path`, `own_tile`, `out_of_range`, `out_of_arc`, `not_now`. `out_of_arc` is for a cone or a shot at a tile outside the arc faced at that step of the plan.

View:

```
{turn, side,
 map: {width, height,
       levels: [[string]],               // the rows of each level, lowest first; yard01 has one
       palette: {char: {terrain: id, object: id | null}},
       types: {id: {height: int,         // in quarters of a level: 0 flat, 2 low cover, 4 a wall
                    colour: "#rrggbb",
                    walk: boolean, see: boolean, cover: boolean}}},
 own: [{id, tile, facing, health, alive, bank, cone: null | {target, width, tiles}}],
 enemies: [{id, side, tile, facing, health}],
 ghosts: [{id, side, tile, facing, turn}], // as last seen, and the turn in which that was
 trails: [{id, side, pieces: [[tile]]}], // never join two pieces
 bodies: [{id, side, tile}],
 doors: [{tile, open}],                  // as last known
 visible: [tile]}
```

Terrains and objects share the `types`, which come from `priv/types.json`. A door is an object type, and its entry is that of a closed one. Every door is in `doors`, which says whether it is open; an open one is drawn flat.

Step view, one for each step of an action phase:

```
{step,
 own: [{id, tile, facing, health, alive, points, bank, cone,   // after the step
        did: {action, target, width}, path: [tile], stopped: boolean}],
 enemies: [{id, side, tile, facing, health, from: tile|null}],
 shots: [{from, shooter, to, target, hit, pct}],
 deaths: [{id, side, tile}],
 ghosts, bodies, doors, visible}         // as in a view
```

- `enemies.from` is the tile of the step before, or null if the enemy was not seen then: do not animate from it.
- In `shots`, `from` and `shooter` are null if that end was not seen, and so are `to`, `target`, and `hit`. `pct` is there for the squad's own shots only. A shot with a `to` and no `target` hit nobody.
- An enemy who dies in a step is still listed in it, with health 0.
- Sight works one way: an enemy who sees the squad from behind is in nothing that the squad is sent. If it shoots, the squad gets the end that lands, with `from` and `shooter` null.

## 4. `Tactics.Matches`, called by a room and by the demos page

```elixir
record(%{build: String.t(), constants: keyword, map: String.t(), seed: integer, roster: Tactics.Sim.roster(),
         turns: [%{plans: %{char_id => plan}, hash: String.t()}], outcome: :draw | {:won, side}})
  :: {:ok, match_id}
fetch(match_id) :: {:ok, record} | {:error, :not_found}
verify(record) :: :ok | {:error, {:turn, pos_integer}}
list(limit) :: [%{id, ended_at: DateTime.t(), map, turns: integer, squads: %{a: integer, b: integer},
                  hostiles: integer, outcome, build, format: integer}]
fetch_demo(match_id) :: {:ok, %{file_name: String.t(), json: String.t()}} | {:error, :not_found}
read_demo!(json) :: record
```

A room records a match once, when it ends. `build` is the full git commit, from `config :tactics, Tactics.Matches, :build`. `verify/1` plays a record again through `Tactics.Sim` and compares the hash of every turn. What `fetch/1` and `read_demo!/1` return has the same shape as what `record/1` took, with integer character ids again. `list/1` has the newest first.

## 5. Demos

`GET /demos` is a page with the last 100 matches. `GET /demos/:id` sends one as an attachment, `tactics-<id>-<map>-<date>.json`, or is a 404. Neither needs a session or a password.

```
{format: 1,                 // the version of this shape
 build: string,             // the full git commit, "dev" outside the image, or "unknown" for
                            // a match from before builds were recorded
 map: string,               // a file in priv/maps/ of that build, without its ending
 seed: int,
 outcome: "draw" | "a" | "b" | "hostile",
 constants: {name: int},    // those of the rules
 roster: [{id, side: "a" | "b" | "hostile", kind: "player" | "sentry" | "patrol" | "hunter"}],
 turns: [{plans: {id: plan}, hash: string}]}   // the hash of the state after the turn
```

Start tiles and posts are dealt in the order of `roster`. A `plan` is that of `lib/tactics/sim/plan.ex`, not a draft. There are no names of players in it. The format counts up when this shape or that of a plan changes; a change of the rules alone is what `build` is for.
