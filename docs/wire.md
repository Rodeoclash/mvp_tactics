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
| `{:side, side}` | lobby | `:ok`, or `{:error, :full}` |
| `{:gun, gun_id}` | lobby | `:ok`, or `{:error, :no_such_gun}`. Nobody's Ready is taken back |
| `{:map, map_id}` | lobby | `:ok`, or `{:error, :no_such_map}`. Everyone's Ready is taken back |
| `{:name, name}` | lobby | `:ok`. The name is trimmed and cut like the one given to `join/4`. A blank one keeps the old name |
| `{:ready, boolean}` | lobby: ready to start. Planning: the plan is locked in | `:ok` |
| `{:add_hostile, :patrol \| :hunter}` | lobby | `:ok`, or `{:error, :full}` |
| `{:remove_hostile, char_id}` | lobby | `:ok` |
| `{:add_bot, side}` | lobby | `:ok`, or `{:error, :full}` if the squad has `team_size` members with its players |
| `{:remove_bot, bot_id}` | lobby | `:ok` |
| `{:draft, draft}` | planning, not ready, alive | `{:ok, preview}`, or `{:error, reason}` with the reason of `Tactics.Sim.plan/3`. The draft before it stands |
| `{:probe, draft}` | planning, alive | the same, but nothing is kept and nobody else is told |
| `:leave` | always | `:ok` |

Anything at the wrong time is `{:error, :not_now}`.

## 2. Messages from a room to a player's `pid`

All are `{:room, event, payload}`. A room sends to each player separately, and a payload holds only what that player's squad may know. Never use PubSub for these.

| Event | Payload | When |
| --- | --- | --- |
| `:lobby` | `%{room_id, you: token's player id, players: [%{id, name, side: side \| nil, gun: gun_id, ready, connected}], bots: [%{id, side: side, gun: gun_id}], hostiles: [%{id, kind, gun: gun_id}], guns: [gun], squads: [side], map: map_id, maps: [%{id, name}], can_start: boolean, last_outcome: nil \| :draw \| {:won, side}}` | on join in the lobby, and whenever it changes |
| `:planning` | `%{turn, max_turns, max_health, constants, guns: [gun], you: char_id \| nil, alive: boolean, names: %{char_id => label}, view, draft, preview, team: [%{id, preview}], ready: [char_id], seconds_left: integer \| nil, step_ms: integer, reach: [tile]}` | as each planning phase begins, and on a join during one |
| `:team_draft` | `%{id, preview}` | a teammate's draft changed |
| `:ready` | `%{ready: [char_id]}` | somebody of the squad pressed or took back Ready |
| `:action` | `%{turn, names, steps: [step_view], step_ms}` | as each action phase begins, and on a join during one, after the `:planning` of that turn |
| `:ended` | `%{outcome: :draw \| {:won, side}, view}` | after the last action phase. A `:lobby` follows |
| `:replaced` | `%{}` | to the old connection, when a second one with the same token takes over. Nothing follows. The page handles it, not the hook |

- `you` is nil for nobody; a player without a side cannot be in a match. `alive: false` means a dead player who watches.
- `names` labels every character the squad may see: the names of players, and `H<id>` for hostiles.
- `draft` and `preview` are the player's own, as the room holds them: an empty draft (`%{"move" => nil, "aim" => nil}`) as a turn begins.
- `team` has the previews of the living teammates, never of anybody else. A bot of the squad is a teammate: its plan is made as the planning phase begins, and its preview is in `team` from the first `:planning` of the turn. It is always in `ready`.
- Since build 6 the plans of a squad's bots are made anew whenever a player of that squad has a `draft` taken, from where the plans of its players end. A `:team_draft` goes to every player of the squad for each bot whose preview changed by it, also to the player whose draft it was. A `probe` changes nothing.
- Since build 7 `:planning` also has `reach: [tile]`: every tile that a move of the player's character can end on in this turn, by the layout and the doors and panes that the squad knows, its own tile not included. It is empty for a dead player. Before any player of a squad has a draft with a move or an aim, the bots of the squad plan as a squad without a player does (SPEC.md 8.3), and those previews are in `team`.
- `maps` are those of the config, in its order. `map_id` is the name of a file in `priv/maps/` without its ending.
- A bot is labelled `Bot <id>` in `names`. A match needs at least one player; bots alone do not make `can_start` true. A player who joins a full squad of players and bots is refused like in a full squad.
- `seconds_left` is nil when `planning_seconds` is 0, and on a join during an action phase. The `:planning` sent then has the view that the turn began with.
- `step_ms` is how long a step is shown, the same as in `:action`.
- Once every player of a match is dead and bots fight on, an `:action` follows each `:planning` at once, because nobody is left to plan.
- `max_health` is the constant `health`.
- `constants` is `%{steps_per_turn, move_max, sight_arc_deg, sight_range}`, and `guns` has what there is to carry, both for labels only. The hook works out nothing from them.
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
| `draft` | `{move, aim}` | `{ok: true, preview}` or `{ok: false, reason}` |
| `probe` | `{move, aim}` | the same |

Ready is a button of the page, not of the hook. The hook must stop sending drafts once the page says the plan is locked; the page tells it with `push_event("locked", {locked: boolean})`.

The hook works out nothing. It keeps the move and the aim that the player has given, sends them, and draws the preview that comes back. To show what a click would do, it sends a probe with the tile under the cursor in its place.

The page sees every draft and its preview go by, and draws the plan and the steps from the preview. What the page and the hook tell each other for the panel is in `docs/hud.md`.

### 3.3 Shapes

Tiles are `[x, y]`, from the top left, from 0, until a map has a second level. A `facing` is a direction `[dx, dy]`, each of -1, 0, and 1, and never both 0.

Gun, for labels only:

```
{id: "shotgun"|"smg"|"rifle", name, cone: "narrow"|"medium"|"wide", range, arm, cycle, damage, loud}
```

Everywhere else a `gun_id` stands for one. The list of `guns` has them in the order of `config/config.exs`.

Draft, in `draft` and `probe`. A plan is one move and then one aim (SPEC.md 2.1 to 3.3):

```
{move: [x, y] | null, aim: [x, y] | null}
```

Both null keeps a cone that is up. A move to the tile on which the character stands is no move. A move that is too long, or that runs out of steps at doors, is cut short, never refused. An aim beyond the range of the gun, from where the move ends, is refused.

A move with a null aim aims ahead (SPEC.md 2.1): the preview has a cone with `ahead: true`, and its `target` is the tile that the rules chose. There is no move without a cone any more.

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
               kept: boolean,          // true = the one that was up before, untouched
               ahead: boolean},        // true = no aim was given, and the move aims ahead
 shots: int,                           // how often the cone could fire in this turn at most
 end: {tile, facing,                   // as the turn ends
       sees: [tile],                   // from there, by the layout and the doors that the squad knows
       chances: [[x, y, pct]]}}        // of this gun from there at a target that stands; the tiles of the cone
```

- If a move uses up every step of the turn, the aim begins in step 1 of the next one. `from_step` is then `steps_per_turn + arm + 1`, and `end.facing` is still the way that the character walked.
- `shots` is for somebody who is in the cone all the time, and counts that the gun may still have to get ready after a shot in the turn before.

Reasons for a refusal: `no_such_character`, `dead`, `invalid_draft`, `outside_map`, `not_walkable`, `no_path`, `own_tile` (an aim at the tile on which the move ends), `out_of_range`, `not_now`.

View:

```
{turn, side,
 map: {width, height,
       levels: [[string]],               // the rows of each level, lowest first; yard01 has one
       palette: {char: {terrain: id, object: id | null}},
       types: {id: {height: int,         // in quarters of a level: 0 flat, 2 low cover, 4 a wall
                    colour: "#rrggbb",
                    model: string | null, // draw /models/office/<model>.glb instead of a box; a box if null
                    walk: boolean, see: boolean, cover: boolean,
                    breaks: boolean}}},   // glass: stops shots until it is broken (SPEC.md 8.2)
 own: [{id, kind, tile, facing, health, alive, gun: gun_id,
        cone: null | {target, tiles, armed: boolean,      // armed = from step 1 of the turn
                      progress: 0..1}}],                  // how far it has armed as the turn begins; 0 for
                                                          // one that is still to begin, 1 when armed
 enemies: [{id, kind, side, tile, facing, health, gun: gun_id}],
 ghosts: [{id, kind, side, tile, facing, gun: gun_id, turn}],   // as last seen, and the turn in which that was
 trails: [{id, side, pieces: [[tile]]}], // never join two pieces
 bodies: [{id, kind, side, tile}],
 heard: [{tile, step, turn}],            // shots of the last two turns that the squad heard and whose
                                         // shooter it did not see in that step (SPEC.md 5.1); `turn`
                                         // is the turn in which it was fired
 glass: [{tile, broken}],                // every pane, as last known
 doors: [{tile, open}],                  // as last known
 visible: [tile]}
```

`kind` is `"player"`, `"bot"`, `"patrol"`, or `"hunter"`.

Terrains and objects share the `types`, which come from `priv/types.json`. A door is an object type, and its entry is that of a closed one. Every door is in `doors`, which says whether it is open; an open one is drawn flat.

Step view, one for each step of an action phase:

```
{step,
 own: [{id, kind, tile, facing, health, alive, gun: gun_id, // after the step
        cone,                                         // as in a view, but armed = in this step, and progress
                                                      // = as the step ends: with an arm of 2 it is 0.5 and
                                                      // then 1, both not armed yet, and then 1 and armed
        did: "move"|"open"|"arm"|"armed"|"idle",
        path: [tile],                                 // the tile entered, or none
        stopped: boolean}],                           // did is "move" then, and path is empty
 enemies: [{id, kind, side, tile, facing, health, gun: gun_id, from: tile|null}],
 shots: [{from, shooter, gun: gun_id|null, to, target, hit, pct,
          broke: tile|null}],            // the pane that the shot broke; `to` is that tile then,
                                         // `target` is null and `hit` is false
 heard: [{tile}],                        // shots heard in this step whose shooter the squad did not see in it
 glass,                                  // as in a view, after the step
 deaths: [{id, side, tile}],
 ghosts, bodies, doors, visible}         // as in a view
```

- `enemies.from` is the tile of the step before, or null if the enemy was not seen then: do not animate from it.
- In `shots`, `from`, `shooter`, and `gun` are null if that end was not seen, and so are `to`, `target`, and `hit`. `pct` is there for the squad's own shots only. It is 0 for one that breaks a pane, because nothing is rolled.
- An enemy who dies in a step is still listed in it, with health 0.
- Sight works one way: an enemy who sees the squad from behind is in nothing that the squad is sent. If it shoots, the squad gets the end that lands, with `from`, `shooter`, and `gun` null. If the squad hears that shot, its tile is in `heard` all the same: hearing is a second way to learn it, and says nothing of where the shot went.
- In a preview's `steps`, `cone.from_step` and the gun's `arm` say when a planned cone is armed; the hook draws a planned cone pale if `from_step` is past the end of the turn and full otherwise. `progress` is for cones that are up already.
- A pane is an object type with `breaks: true`. A whole one is drawn by its type; a broken one is open floor. The model ids of the office are `cabinet`, `counter`, `desk`, `desk_computer`, `glass`, `pillar`, `plant`, `printer`, `server_rack`, `sofa`, `table`, and `whiteboard`; a type with a model that the client does not have is drawn as a box of its height and colour.
- In a preview, `end.chances` has 0 for a tile behind a whole pane.
- A squad knows a pane as it last saw it. It also knows each one that it broke itself, even if the tile of the pane is not in its sight.

## 4. `Tactics.Matches`, called by a room and by the demos page

```elixir
record(%{build: String.t(), constants: Tactics.Sim.constants(), map: String.t(), seed: integer, roster: Tactics.Sim.roster(),
         turns: [%{plans: %{char_id => plan}, hash: String.t()}], outcome: :draw | {:won, side}})
  :: {:ok, match_id}
fetch(match_id) :: {:ok, record} | {:error, :not_found}
verify(record) :: :ok | {:error, {:turn, pos_integer}}
list(limit) :: [%{id, ended_at: DateTime.t(), map, turns: integer,
                  squads: %{squad => integer},  # every squad of the config, 0 for one that was not in the match
                  hostiles: integer, outcome, build, format: integer, replays: boolean}]
fetch_demo(match_id) :: {:ok, %{file_name: String.t(), json: String.t()}} | {:error, :not_found}
read_demo!(json) :: record
```

A room records a match once, when it ends. `build` is the full git commit, from `config :tactics, Tactics.Matches, :build`. `verify/1` plays a record again through `Tactics.Sim` and compares the hash of every turn. What `fetch/1` and `read_demo!/1` return has the same shape as what `record/1` took, with integer character ids again. `list/1` has the newest first. `replays` is false for a match of an older format: it is listed and can be downloaded, but `read_demo!/1` refuses it and `verify/1` fails at turn 1.

## 5. Demos

`GET /demos` is a page with the last 100 matches. `GET /demos/:id` sends one as an attachment, `tactics-<id>-<map>-<date>.json`, or is a 404. Neither needs a session or a password.

```
{format: 5,                 // the version of this shape
 build: string,             // the full git commit, "dev" outside the image, or "unknown" for
                            // a match from before builds were recorded
 map: string,               // a file in priv/maps/ of that build, without its ending
 seed: int,
 outcome: "draw" | "a" | "b" | "hostile",
 constants: {name: int | gun_id | [object]},   // those of the rules, the guns as in config/config.exs
 roster: [{id, side: "a" | "b" | "c" | "d" | "hostile", kind: "player" | "bot" | "patrol" | "hunter",
          gun: gun_id}],
 turns: [{plans: {id: plan}, hash: string}]}   // the hash of the state after the turn
```

Start tiles and posts are dealt in the order of `roster`. A `plan` is that of `lib/tactics/sim/plan.ex`, not a draft: `{move: [direction], aim: tile | null}`, with a direction for each tile of the way. There are no names of players in it. The format counts up when this shape or that of a plan changes; a change of the rules alone is what `build` is for. Format 1 is from before guns, format 2 from before bots, format 3 from before four squads, and format 4 from before the constants of how a bot closes in; none of them can be played again.

## 6. Build 9: four squads, and no sentry

- `side` is one of the squads of the config, `:a | :b | :c | :d`, in that order. On the wire it is `"a"` to `"d"`. The side of a hostile is `:hostile`, as before. No code outside the config names the squads one by one: the rules, the rooms, the pages, and the hook all take the list.
- `:lobby` has `squads: [side]`, the squads of the config in their order. The lobby page draws one column for each.
- An outcome is `:draw` or `{:won, side}`, where `side` is a squad or `:hostile`.
- The kinds of a hostile are `:patrol` and `:hunter`. There is no `:sentry` anywhere: not as an action, not as a kind in a view, not as a constant.
- A view is made for one squad, as before. Every other squad and the hostiles are its enemies. Each character in a view has its `side`, so that the hook can tint it.
- A map file has `starts` with one key for each squad, `"a"` to `"d"`, each a list of `team_size` entries `{"tile": [x, y], "facing": [dx, dy]}`. A map without all four is not valid.
- An entry of a map's palette may have `"turn"`: 0, 1, 2, or 3 quarter turns of its object, clockwise seen from above, 0 if left out. It is for the view only and reaches the hook with the object of the tile. No rule reads it.
- The roster of a demo names sides `"a"` to `"d"` and `"hostile"`.
- The demos page shows the number of members of each squad in one column for each.

The colours of the squads, the same in the lobby and on the board. The page has them as CSS variables `--squad-a` to `--squad-d`, the hook as constants, and neither is sent over the wire:

| Squad | Colour |
| --- | --- |
| A | `#4a90e2` |
| B | `#e0489a` |
| C | `#3fbf7f` |
| D | `#f08a24` |

A hostile is none of these, and is a different model (SPEC.md 8.4).
