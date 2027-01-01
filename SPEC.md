# Isometric tactics: exploration spec

Working title: none. This spec covers the first builds of an exploration. Its purpose is to find out, cheaply, whether simultaneous-turn tactics seen from above is fun, before anything of the larger game (section 12) is built. Most of what is built here is expected to be thrown away.

Nothing is built yet. Everything below is the agreed target for the first playable (section 10), except where a section says otherwise.

The predecessor is the first-person prototype in `/Users/samuel/Sites/fps_game_mvp`. It is reference material only. What carries over is the thinking: the fun is in out-predicting the other side, plans are locked before anything resolves so latency does not matter, and the core has to feel good before anything is added.

## 1. Concept

A tactics game on a square grid, drawn in an isometric view, played in simultaneous turns. Every player controls one character. All players plan a turn of 8 steps at the same time, then all plans resolve together, step by step. Characters shoot in two ways: an overwatch cone that fires by itself at enemies who enter it, and manual shots at a tile.

The first playable is a combat harness: one map, rooms that people join by link, and computer-controlled enemies of three kinds.

## 2. Core loop

A match is a sequence of turns. Each turn has two phases.

1. **Planning.** The board is frozen. Every player builds a plan for the next turn. It ends when every connected player has pressed Ready, or when `PLANNING_SECONDS` runs out.
2. **Action.** The server resolves all plans together and sends each team what it could see. Each client plays that back, one step every `PLAYBACK_STEP_MS`.

### 2.1 Steps and points

- A turn has `STEPS_PER_TURN` steps (8). In each step a character does one thing.
- A character gets `POINTS_PER_TURN` points (8) each turn. Every step spent on an action costs one point. Waiting is free.
- Everyone's step 1 resolves together, then everyone's step 2, and so on. So "I cross the doorway on step 2, before your cone is up on step 3" is a real plan.

### 2.2 Actions

| Action | Steps | Points | What it does |
| --- | --- | --- | --- |
| Move | 1 | 1 | One tile, in any of 8 directions. Not diagonally between two blocked tiles. Moving into a closed door opens it instead, and the character stays where it is. |
| Wait | 1 | 0 | Nothing. The point stays unspent. |
| Face | 1 | 1 | Turns on the spot to any of the 8 directions (section 5). |
| Overwatch | 1 to 3, by width | the same | Sets up a cone towards a tile (section 3). It is armed from the step after the last one of these. |
| Shot | 1 | 1 | Fires once at a tile (section 4.2). |

### 2.3 Banked points

- Points that are unspent when a turn ends carry over to the next turn, up to `BANK_MAX` (4, half a turn). What is banked replaces what was banked before.
- Banked points are spent by themselves, and there is no order for it. Each of them is added to a move step, which then covers two tiles (a sprint). The first move steps of a turn that have two more tiles of their way ahead take them, one each, until the bank is empty. So whoever waited gets away faster and farther the turn after, never longer, as in the FPS.
- A step that covers one tile, and one that opens a door, takes no banked point.
- Points paid as upkeep for a cone (section 3.3) are spent, and do not bank.

### 2.4 What a player sees while planning

- The whole layout of the map. Only characters and the state of doors are hidden.
- Every tile that anyone on the team has a line of sight to, and the enemies on them.
- For each enemy that was seen and is not in sight now: a ghost on the tile where it was last seen, and the steps of its way that the team saw, as a trail. Steps that were not seen are not shown, and pieces are never joined. A ghost lasts through the turn in which its enemy was last seen. From the next turn on it goes as soon as the team sees its tile empty, or sees that enemy again.
- Their own plan, as the server previews it (section 6): where they are on each step, the points left, the tiles their cone will cover, and the chance to hit a tile from where they will stand.
- The drafts of teammates, as ghosts. Nothing of any other team's plan.
- The last action phase again, on request.

## 3. Overwatch

### 3.1 The cone

- A cone starts at the character and points at a tile that the player picks. It reaches `WEAPON_RANGE` tiles.
- The tile has to be in the arc that the character faces (section 5) when the setup begins. Setting up a cone does not turn anybody: to watch what is behind, one turns first.
- It has one of three widths. A tile is in the cone if it is as far to the side of the cone's axis, at most, as the width allows for its distance along the axis:

| Width | Sideways for each tile along the axis | About | Steps and points to set up | Upkeep per turn |
| --- | --- | --- | --- | --- |
| Narrow | 1/4 | 14° either side | 1 | 5 |
| Medium | 1/2 | 27° either side | 2 | 6 |
| Wide | 1 | 45° either side | 3 | 7 |

- A narrow cone is quick and a wide one is slow. That is the trade from the FPS.
- A cone covers only tiles that its owner has a line of sight to at that moment.

### 3.2 Firing

- An armed cone fires one shot in every step at the nearest enemy that is in it, after everyone has moved in that step. Nearest by distance, and by the lowest character number among equals.
- Each shot rolls to hit (section 4.1).

### 3.3 Holding

- A cone stays up until its owner does anything but wait. Moving, sprinting, a shot, or setting up another cone takes it down.
- It also stays up over the end of a turn. A plan says whether it holds the cone. If it does, and its first step is a wait, the owner pays the upkeep of its width out of that turn's points as the turn begins, and the cone is up from step 1. If the owner cannot pay, if the plan does not hold it, or if the plan acts in step 1, it is down from step 1 and costs nothing.
- What is left of the points can be spent later in the turn, which takes the cone down, or banked.
- Every turn therefore starts with some cones up, but never for nothing.

## 4. Shots and damage

### 4.1 The roll

Every shot rolls against a chance to hit, in whole percent:

- `HIT_NEAR_PCT` (90) up to `HIT_NEAR_RANGE` (4 tiles), falling evenly to `HIT_FAR_PCT` (40) at `WEAPON_RANGE` (14 tiles). Nothing is hit beyond that.
- Less `COVER_PENALTY_PCT` (30) if the target is in cover: the tile next to the target, on the line towards the shooter, is low cover.
- Less `MOVING_PENALTY_PCT` (20) if the target moved in this step, or `SPRINT_PENALTY_PCT` (35) if it sprinted.
- Never below `HIT_MIN_PCT` (5) or above `HIT_MAX_PCT` (95).

A hit takes `SHOT_DAMAGE` (40) from `HEALTH` (100): three hits kill. A character that stands in view of an armed cone or of somebody who shoots at it can be dead within three steps. Death is meant to be fast to start with, and these numbers are the ones most likely to be tuned.

All rolls come from one generator that is seeded per match and is part of the match state, so a recorded match replays exactly.

### 4.2 Manual shots

- A shot is aimed at a tile within `WEAPON_RANGE`, not at a character. It is fired after everyone has moved in that step, from where the shooter is then.
- It hits, with the roll above, an enemy who is on that tile then, if the shooter has a line of sight to the tile. Otherwise it hits nothing.
- So shooting at somebody in view who stands still is quick and sure, and shooting at somebody who moves is a guess at the tile.
- The tile has to be in the arc that the shooter faces then. A shot at a tile outside it hits nothing.

### 4.3 What shots do not do yet

- Nothing can be hurt but characters: walls and doors take no damage yet, though that is intended (section 12).
- There are no weapons with a splash yet.
- Characters never hide each other and never stop a shot. Shots never hit one's own team.

## 5. Sight

- A character faces one of 8 directions. It sees the tiles within `SIGHT_ARC_DEG` (180, so the half of the board in front of it and the tiles level with it) up to `SIGHT_RANGE`, along lines of sight. Walls and closed doors end a line. Low cover does not. Its own tile it always sees.
- Moving turns a character the way it goes, for nothing. Turning on the spot is the Face action. Nothing else turns anybody: not a cone, not a shot, not being shot at.
- A line of sight is the same in both directions, but sight is not any more: whoever is behind somebody sees without being seen.
- Which way a character faces is shown to whoever sees it.
- Hostiles see by the same rule. So one can get behind a sentry, or follow a patrol.
- A team sees what any of its living members sees.
- **Hidden information stays on the server.** A client is sent only what its team could see:
  - In the action phase, an enemy is in the playback only for the steps in which somebody of the team had it in sight, after the moves of that step.
  - A shot is shown if the team sees where it came from or where it went. Of the end that the team does not see, nothing is told.
  - The cones of other teams are never shown. One's own team's cones are.
  - Health of enemies is shown while they are in sight.
- A dead player goes on watching with the sight of the team.

## 6. Preview

The server computes every preview, and the client only draws and animates. The rules exist once, in Elixir.

- Whenever a player changes the draft of the plan, the client sends it. The server checks it, keeps it as that player's draft, and answers with the preview of section 2.4. A draft that breaks a rule is refused with the reason, and the draft before it stands.
- A preview is worked out from what the team knows. It takes no account of enemies out of sight, so a way that a hidden enemy blocks previews as free. What really happens is decided when the turn resolves.
- When the planning time runs out, the latest draft counts as it stands.

## 7. Resolving a step

Within one step, in this order:

1. Cones that are taken down, and those that a plan does not hold, go down. Upkeep is paid in step 1.
2. Everyone moves at once. Doors that somebody walks into open.
3. Sight is worked out for every team.
4. Every armed cone and every manual shot fires, at the same time. Damage is added up, and then taken. So two characters can kill each other in the same step.
5. Whoever has no health left is dead, and stays on the board as a body that blocks nothing.
6. Cones whose setup ended in this step are armed from the next one.

Moving at once:

- Two characters who want the same tile in the same step both stay where they are.
- So do two who want to swap tiles.
- A character can move onto a tile that another one leaves in the same step, if that one gets away.
- A character who is stopped loses the point all the same, and carries on with the rest of the plan from where it stands. A later move that is no longer possible is lost in the same way.
- Nothing here depends on the number of a character.

## 8. The harness

### 8.1 Rooms

- A room is created on the front page and shared by its link, `/r/<id>`. No accounts: a player enters a name.
- In the lobby each player joins Squad A or Squad B, each of up to `TEAM_SIZE` (4). Anyone can add and remove hostiles, up to `MAX_HOSTILES` (8), each with an archetype.
- Hostiles are a third side. They are enemies of both squads, and do not fight each other.
- So a room can be one person against hostiles, a squad against hostiles, two squads against each other, or two squads and hostiles.
- A match starts when everyone in the lobby is Ready, and at least two sides have somebody.
- A match ends when at most one side has anybody alive, or after `MAX_TURNS` (40), which is a draw. Nobody respawns. Afterwards the room is back in the lobby.
- A player who disconnects stays in the match and waits, holding a cone if one is up and can be paid for. Opening the link again in the same browser gives the place back.

### 8.2 The map

One hand-made map, `yard01`, about 36 x 24 tiles: open ground with low cover, a building of a few rooms with doors, and two or three ways between the ends.

A map is a data file of tiles, so that maps can later be generated or built by players:

| Tile | Walk | See through | Cover |
| --- | --- | --- | --- |
| Floor | yes | yes | no |
| Wall | no | no | hides everything |
| Low cover | no | yes | yes (section 4.1) |
| Door, closed | opens when walked into | no | hides everything |
| Door, open | yes | yes | no |

It also holds the start tiles of each squad with the direction they face, and `MAX_HOSTILES` posts for hostiles, each with a tile, a direction to face, and a route to patrol. Doors are closed when a match starts, and stay open once opened.

From build 2 on, the format is made for what is to come (sections 10 and 12), though `yard01` stays as it is:

- A map is a list of levels, one above the other, each a grid of characters. `yard01` has one.
- A palette in the map says what each character stands for: a terrain, and at most one object on it.
- Terrains and objects are types in a data file of their own, each with what the rules need (can it be walked on, does it end a line of sight, does it give cover) and what the view needs (how high it stands, its colour). The rows of the table above are the first types. No rule names a type: rules read the properties.

### 8.3 Hostiles

Hostiles follow fixed rules that a player can learn by watching. Each gets only what it sees itself (hostiles do not share sight), and remembers where it last saw an enemy. The same state, memory, and archetype always give the same plan. They plan by the rules of section 2 like anyone.

| Archetype | Rule | What it is there to teach |
| --- | --- | --- |
| Sentry | Never moves. Holds a medium cone the way its post faces. Once it has seen an enemy, it sets a narrow cone at where it saw that one last. After `HOSTILE_FORGET_TURNS` (2) without seeing anybody, it turns back. | Crossing a watched line: by timing, or by another way |
| Patrol | Walks its route, 5 tiles a turn. Once it has seen an enemy, it stops, and sets a medium cone at where it saw that one last in the next turn. After `HOSTILE_FORGET_TURNS` without seeing anybody, it walks on. | Reading a route, and being where it does not look |
| Hunter | Stands at its post until it has seen an enemy. Then it runs to where it saw that one last, up to 6 tiles a turn, sprinting when it has banked points. With an enemy in sight within 6 tiles when the turn begins, it sets a narrow cone at it instead and holds. Having got there and seen nobody for `HOSTILE_FORGET_TURNS`, it goes back. | Using one's own trail as bait |

Since build 2 every hostile faces a direction and sees only its arc, like anyone:

- A sentry never turns by itself. Its cone goes back to the way its post faces, and everything it aims at was seen in its arc.
- A patrol sees ahead as it walks, and can be followed until its route turns back. If what it saw is behind it by the time it stops, it spends a step on turning before it sets its cone.
- A hunter takes notice only of what comes into its arc. Back at its post, it turns the way the post faces.
- **Being hurt turns a hostile round.** A hostile that has lost health, and sees nobody and has seen nobody since, spends the first step of its next turn on turning right round, and waits. Hurt again without seeing anybody, it turns a quarter turn on. After `HOSTILE_FORGET_TURNS` without seeing anybody or being hurt, it faces the way of its post again. So the first shots into a back are free, and the next ones are not.

### 8.4 The view

From build 2 on. Still flat colours and plain boxes: the view is there to read the board.

- The board is a 3D scene seen by a camera without perspective at a fixed angle from above, as in XCOM. Tiles, walls, and cover are boxes.
- The wheel zooms. Dragging or the arrow keys scroll. The view centres on the player's character as a planning phase begins, and a key brings it back there.
- The view turns in quarter turns, and swings round instead of jumping.
- The action phase plays as one piece, almost like a film, as it did in the FPS: nothing stops between steps, and weapons are seen to fire although a shot hits or misses in an instant.
- An enemy that crossed the squad's sight leaves a faint trail where it was seen, in the playback and while planning after it.
- Zoomed in, a small map in the top right shows the whole board as the squad knows it, with a frame for what is in view. A click on it moves the view.
- A character is a free model that shows which way it faces, tinted by its side. The game is meant to be cyberpunk, and the model should fit that.
- Characters move smoothly from tile to tile in the playback, with no stop between two steps of the same walk. A shot is a short tracer with a flash at the muzzle and a mark where it hits, not a line that stands.
- A door is a thin leaf in a frame, and is seen to open.
- The lower part of the screen is a panel in HTML, driven by the mouse as in XCOM or Fallout: who the character is and its health, the points of the turn as dots (spent, paid as upkeep, left, banked), a button for each action, and Ready with the clock. A click on a tile without an action chosen is a move. Every button has a key.
- `W`, `A`, `S`, `D` scroll the view, like the arrow keys.
- While planning, each teammate's plan is drawn as its way.

### 8.5 Recorded matches

Every match is recorded: the constants, the map, the seed, everyone's plan for every turn, and a hash of the state after each turn. That is enough to play it again exactly, and a test does so. Records are rows in Postgres, which is the only thing the harness stores. There is no viewer.

As in the FPS, the records are demos that anyone can fetch:

- `/demos` lists the recorded matches, newest first, and each can be downloaded as a JSON file. There is no password.
- A demo names the version of its format, and the build (the git commit) that recorded it. It plays again exactly only on that build, or on one with the same rules.
- Names of players are not in a demo.

## 9. Tunable constants

Every value below lives in one config file, `config/config.exs`, under its name in lower case. Changing one must not require touching code. The first table is passed into the rules and stored with each recorded match. The second belongs to rooms and the client.

| Constant | Start value | Meaning |
| --- | --- | --- |
| `STEPS_PER_TURN` | 8 | Steps in a turn |
| `POINTS_PER_TURN` | 8 | Points a character gets each turn |
| `BANK_MAX` | 4 | Most unspent points that carry over to the next turn |
| `HEALTH` | 100 | Health of a character |
| `SHOT_DAMAGE` | 40 | Damage of a hit |
| `WEAPON_RANGE` | 14 | Tiles that a cone and a shot reach |
| `SIGHT_RANGE` | 18 | Tiles that a character sees |
| `SIGHT_ARC_DEG` | 180 | Width of the arc that a character sees, around the direction it faces. 360 sees all round |
| `FACE_POINTS` | 1 | Points that turning on the spot costs |
| `HIT_NEAR_PCT`, `HIT_NEAR_RANGE` | 90, 4 | Chance to hit up to that many tiles |
| `HIT_FAR_PCT` | 40 | Chance to hit at `WEAPON_RANGE` |
| `COVER_PENALTY_PCT` | 30 | Taken off for a target in cover |
| `MOVING_PENALTY_PCT` | 20 | Taken off for a target that moved in the step |
| `SPRINT_PENALTY_PCT` | 35 | Taken off for a target that sprinted in the step |
| `HIT_MIN_PCT`, `HIT_MAX_PCT` | 5, 95 | Bounds of the chance to hit |
| `CONE_NARROW_SETUP`, `CONE_MEDIUM_SETUP`, `CONE_WIDE_SETUP` | 1, 2, 3 | Steps and points to set up a cone |
| `CONE_NARROW_UPKEEP`, `CONE_MEDIUM_UPKEEP`, `CONE_WIDE_UPKEEP` | 5, 6, 7 | Points to hold a cone for a turn |
| `HOSTILE_FORGET_TURNS` | 2 | Turns without seeing anybody after which a hostile goes back to what it did |

| Constant | Start value | Meaning |
| --- | --- | --- |
| `PLANNING_SECONDS` | 30 | Upper bound on the planning phase. 0 means no limit |
| `PLAYBACK_STEP_MS` | 500 | Wall-clock time to show one step |
| `TEAM_SIZE` | 4 | Players in a squad |
| `MAX_HOSTILES` | 8 | Hostiles in a room |
| `MAX_TURNS` | 40 | Turns after which a match is a draw |
| `EMPTY_ROOM_TTL_SECONDS` | 300 | How long a room stays open with nobody connected |
| `MAP` | `yard01` | The map that rooms play |

## 10. The first playable, and the order it is built in

The test: Samuel plays the harness alone against hostiles, and with others when he likes, and says whether there is something in it. There is no pass mark: he will know it when he sees it.

Build order, riskiest first:

1. **The rules, in plain Elixir.** Plans, steps, moving at once, sight, cones, shots, banking, the three hostiles, the per-team filter, and the preview, as pure functions with tests. With it a benchmark of resolving a turn and of computing a preview with 16 characters on `yard01`. This answers whether Elixir is fast enough to run the simulation, before anything depends on the answer.
2. **A playable room.** Lobby, the turn loop with its timer, drafts and previews over the socket, and the client: the board in an isometric view, the step strip, planning, and playback. One person can play against hostiles.
3. **Recorded matches in Postgres,** and the test that replays one.

Step 2 is what can be played. If planning a turn on the step strip is not pleasant alone against hostiles, that is reworked before anything else is built.

All three are built. What Samuel asked for after the first play comes in two builds, so that it can be told which of them changed how it plays:

4. **Build 2: facing and the view.** Sight in an arc, the Face action, cones and shots only into the arc (sections 2.2, 3.1, 4.2, 5). The board as a 3D scene with zoom, scrolling, turning, a small map, and a model for characters (section 8.4). The map format with levels, a palette, and types (section 8.2), with `yard01` still on one level.
5. **Build 3: height.** A second level with stairs, sight and shots between levels, looking down where a floor has a gap, and hiding the levels above the player's character. Not specified yet.

## 11. Out of scope for the first playable

- Grenades, weapons with a splash, more than one weapon, ammunition, reloading.
- Walls and doors that take damage. Closing a door.
- Revives and a downed state.
- Items, inventory, anything a character carries.
- An objective, an exit, extraction.
- Town, accounts, persistent characters, daily limits.
- Text cues for what was not seen ("gunfire to the east").
- More than one level on a map, until build 3.
- Generated maps, a map editor, more than one map.
- A viewer for recorded matches.
- Companions, drones, programming in the game.
- Sound. Art beyond flat shapes, colours, and text labels.
- Touch and gamepad controls.
- A login. The deployed game is open to anyone with the address, as the FPS was.

## 12. Where this is meant to go

None of this is scope. It is listed so that early choices do not rule it out by accident.

- The tactics of XCOM, in teams of up to four, each player one character.
- The multiplayer shape of Legend of the Red Dragon: a limited number of missions a day.
- A social, non-combat mode in the manner of Habbo Hotel: an inn, training, towns, houses that players fit out.
- The combat mode as an extraction shooter: a dungeon that one goes into and has to get out of. Mostly against the environment, with some dungeons where squads meet.
- The depth of NetHack.
- Objects that define UI when held, as in Space Station 13.
- Arriving somewhere and exploring it, as in Hired Guns.
- Programming inside the game, perhaps for companions such as drones.
- Later: a look from early-2000s graphic design.

What has been kept open for these so far:

- A player can own more than one unit in the data, though everyone has one.
- Maps are plain tile data.
- Teams are a number on a character, and any number of sides can be in a match.

## 13. Risks and open questions

- **Out-guessing rule-followers may not be fun.** The FPS was about out-predicting a mind, and its bots were never a measure of fun. Here most opponents are hostiles with fixed rules. If a single one is solved at once, depth has to come from mixes, fog, and what is at stake. If it is flat, the first things to try are hostiles that show what they intend, and text cues.
- **A right guess can miss.** The FPS took out random spread because a guess that comes true has to pay. Here rolls are in on purpose. If overwatch feels unrewarding, the `HIT_` constants are the lever.
- **Fast death, now also from behind.** A character can die within a turn. Since facing, whoever is shot from outside the arc sees the hit but not where it came from. Once death costs something, that may be too harsh. Revives are the intended answer, later.
- **A character alone is blind behind.** Facing was asked for after the first play. Whether turning on the spot for a step and a point is the right price, and whether 180 degrees is the right arc, is for play to show. `SIGHT_ARC_DEG` and `FACE_POINTS` are the levers, and 360 is the old rule.
- **A cone along the edge of the arc** loses the half that lies behind the character, as a cone covers only what its owner sees.
- **Holding a cone may still be cheap.** Upkeep leaves 1 to 3 points, which bank. A cone set up anew each turn costs less than holding one, and only leaves step 1 open. Whether that gap is worth the upkeep is for play to show. The `CONE_` constants are the levers.
- **Eight steps may be too coarse or too much.** Too few steps leave no room for timing; too many make a plan a chore. `STEPS_PER_TURN` and `POINTS_PER_TURN` are the levers.
- **Nothing to go for.** Without an objective, the best play against hostiles may be to wait. An exit or an objective is the first addition to consider.
- **Diagonal moves cost the same as straight ones,** so going diagonally is faster. It is simple; whether it bothers is open.
- **Previews over the internet.** Every change of a plan is a round trip. Locally that is instant. Over a real network it has not been measured.
- **Daily limits and a social mode pull against each other.** One asks people to leave, the other to stay. Not yet discussed.
- **A slow player sets the pace** for the room up to the timer, as in the FPS.

### 13.1 Tried and removed

|Tried|Why it went|
|---|---|
|Sight all round|After the first play a character got a direction to face and sees an arc in front, so that one can get behind somebody|
|A flat canvas drawn back to front|Could not be zoomed and scrolled, and drawing in the right order gets hard with levels and tall things. A 3D scene with a fixed camera orders itself|
|Upkeep for a held cone also when the plan acts in step 1|A player who held a cone and then walked got one step and did not see why|
|An order to sprint|Samuel: banked points should be used by themselves|
|A strip of big tiles for the steps of a plan|Samuel did not like them. Dots for the points, in a panel in HTML|
|The robot as the model of a character|Samuel hated it. Something cyberpunk instead|
|Shots as lines that stand for a step, and figures that hop from tile to tile|Felt clunky, like a PC game of the late 90s|

### 13.2 Measured

**Elixir is fast enough for these rules.** `just bench`, on `yard01` with 16 characters (two squads of four and eight hostiles), 40 turns from the middle of a match with about 21 shots each, in Docker on this Mac:

| What | Median | 99th percentile | Memory |
| --- | --- | --- | --- |
| Resolving a turn | 0.40 ms | 0.94 ms | 1.0 MB |
| A preview (a walk and a cone) | 0.16 ms | 0.35 ms | 266 kB |
| A hostile's plan | 2.3 µs | 113 µs | 6 kB |
| A squad's view of a turn, with its playback | 2.3 ms | 5.5 ms | 5.5 MB |

A preview on every change of a plan is therefore no load to speak of: one core answers about 6,000 a second. Not measured: the round trip over a real network, and larger maps, whose cost grows with the number of tiles in sight.

## 14. Decisions made while writing this spec

These were not asked in the interview. Each is a starting position and can be changed.

Rules:

- A turn always has 8 steps. Banked points do not make it longer: they are spent only on sprinting, one with each move step that covers two tiles.
- Since the sprint order went, the bank empties into the first move steps of a turn that can use it. A player cannot keep it for a later move of the same turn, or for the turn after, except by not walking two tiles on.
- Any action but waiting takes a cone down. A character does not walk with a cone up. (The interview said that one could "hold and still shuffle a tile or two". As written, the points left after upkeep can be spent on that, but the cone goes down with the first of them.)
- Upkeep is paid whole as the turn begins, not step by step. A plan that acts in its first step pays none, whatever it says about holding: the cone would go down in that step anyway. What counts is the first step, so an order that takes no step, like walking to one's own tile, does not.
- There is no quick re-aim of a cone that is up. Another cone costs its whole setup.
- A cone is armed from the step after its setup ends, and fires once in every step.
- A cone has three widths and no free choice of angle. Its reach is that of the weapon.
- A cone covers only what its owner sees, not what the team sees.
- Moves in 8 directions at the same cost. No move diagonally between two blocked tiles.
- A character who is stopped loses the point and carries on with the plan.
- Walking into a closed door opens it and takes the step. Doors do not close.
- Low cover cannot be walked on. Cover counts only for the tile right next to the target.
- The moving penalty counts for the step of the shot alone.
- No friendly fire. Characters do not block sight or shots.
- Damage of a step is taken at once, so two characters can kill each other.
- The whole layout of the map is known to everyone. Only characters and doors are hidden.
- A shot is shown to a team that sees either end of it, with nothing about the end it does not see.
- Teammates see each other's drafts.
- Nobody respawns. A match ends when one side is left, or as a draw after 40 turns.
- Hostiles are one side of their own, do not share sight, and know only what they see themselves.
- Two squads and the hostiles, chosen in the lobby, so that one harness covers play alone, together, and against each other.
- An empty plan holds a cone that is up if it can be paid for.
- All rule arithmetic is in whole numbers. Ranges are straight-line distances between tile centres, and the fall of the chance to hit counts in tenths of a tile, rounded down.
- A sprint is two moves, one in each half of a step; whoever walks moves in the first half. The rules for moving at once hold for each half, and for two who would end the step on the same tile. A tile counts as wanted by two even if one of them could not have got there.
- A sprint that covers only one tile counts as walking for the chance to hit.
- Opening a door is a step of the plan. If somebody else opened it first, the character stays and pays all the same, so that the rest of its way keeps in step.
- A way is the shortest that the squad knows of. A closed door counts as two steps, and characters in sight are walked round where that is possible.
- A line of sight that runs exactly between two tiles passes if either is open, and is blocked between two blocking tiles that touch at a corner. For cover, such a line counts if either tile is low cover.
- A shot without a line of sight, or out of range, can be planned, and hits nothing. Every shot rolls, also one at an empty tile.
- Bodies are remembered once seen. Whoever dies in a step still sees in that step.
- Among several enemies a hostile picks one in sight, then the one seen latest, the nearest, and the lowest number. A hunter that has arrived, or cannot get closer, goes home after `HOSTILE_FORGET_TURNS`, at 6 tiles a turn. The 5 and 6 tiles a turn of patrols and hunters are in the code, not in the config.
- A squad is never told the archetype of a hostile.

Facing, in build 2:

- Turning on the spot costs a step and a point, and goes to any of the 8 directions in one step, however far that is.
- The arc is 180 degrees to start with: everything that is not behind the character.
- A cone and a shot do not turn anybody. The target of a cone has to be in the arc as its setup begins, and that of a shot as it is fired.
- A character who is stopped on its way keeps the direction of its last step that worked.
- Being shot at does not turn anybody, and tells nothing but what the playback shows.
- The order to face is given by a tile, and the server picks the nearest of the 8 directions.
- The seed of a match shuffles which archetype stands at which post, so that the list in the lobby does not tell which `H` is which.
- Opening a door turns the character to it.
- A cone whose target is out of the arc when its setup begins, because a move before it was stopped, costs its steps and points and never comes up.
- The edges of the arc count as inside. The arc can be 90, 180, 270, or 360 degrees.
- A hostile that is hurt and sees nobody turns round (section 8.3). The FPS had the same rule for its bots. Players are not turned by anything.
- A character that is stopped by somebody it does not see is told only that it was stopped.
- In the view, a block that would hide a character, a ghost, a body, the end of a plan, or the tile under the mouse is cut down to a low rim. The camera does not follow the playback.
- The model of a character is "SWAT", and its gun "Scifi Smg", both by Quaternius under CC0, from poly.pizza. The character of the Cyberpunk Game Kit looked like a robot again.
- Build 3: patrols and hunters spend their bank like anybody, so a patrol covers its 5 tiles in about 3 steps after a turn of standing, and is harder to hit then.
- Each order to go is a way of its own: two orders of one tile each do not join into a sprint.
- A shot is shown halfway through its step. Health in the panel changes when the turn has played, not during it.
- A chosen action lasts for one click. Right click, Escape, or the button again goes back to moving.
- Demos: the list shows the last 100; older ones can be fetched by their id. A demo names its map and does not hold it. Matches from before build 3 have the build `unknown`.
- The panel is HTML of the LiveView page, not React: the page is LiveView already and the room holds every draft, so nothing is kept twice.

Technical:

- The board is drawn with Three.js from build 2 on.
- One Mix project at the root, named `tactics`. No Rust and no WASM.
- The server is at `http://localhost:4010`, because another project on this Mac holds 4000 and 4100.
- A player's orders are high-level (walk to this tile, watch that one), and the server finds the way, so that the client works out nothing.
- The rules are a pure Elixir context without processes, clocks, or host randomness. The generator is `:rand` with an explicit state that is kept in the match state.
- One process per room, as in the FPS.
- The pages are Phoenix LiveView. The board is one canvas, drawn by a TypeScript hook, in flat colours.
- Recorded matches are rows in Postgres, from the first build, so that the Postgres hunch is tested on something real, however small.
- Tests guard the rules, determinism, the per-team filter, and the replay of a recorded match. Three browser tests in Docker, against the production image, cover a turn, a match of two players, and Ready pressed while orders are on their way; how things look is not tested.
