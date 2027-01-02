# Isometric tactics: exploration spec

Working title: none. This spec covers the first builds of an exploration. Its purpose is to find out, cheaply, whether simultaneous-turn tactics seen from above is fun, before anything of the larger game (section 12) is built. Most of what is built here is expected to be thrown away.

Nothing is built yet. Everything below is the agreed target for the first playable (section 10), except where a section says otherwise.

The predecessor is the first-person prototype in `/Users/samuel/Sites/fps_game_mvp`. It is reference material only. What carries over is the thinking: the fun is in out-predicting the other side, plans are locked before anything resolves so latency does not matter, and the core has to feel good before anything is added.

## 1. Concept

A tactics game on a square grid, drawn in an isometric view, played in simultaneous turns. Every player controls one character. All players plan a turn at the same time: one move, and then one aim. Then all plans resolve together, step by step. A character shoots by itself at enemies who are in the cone that it aims, as in the FPS: whoever stops sooner is armed sooner.

The first playable is a combat harness: one map, rooms that people join by link, and computer-controlled enemies of three kinds.

## 2. Core loop

A match is a sequence of turns. Each turn has two phases.

1. **Planning.** The board is frozen. Every player builds a plan for the next turn. It ends when every connected player has pressed Ready, or when `PLANNING_SECONDS` runs out.
2. **Action.** The server resolves all plans together and sends each team what it could see. Each client plays that back, one step every `PLAYBACK_STEP_MS`.

### 2.1 A plan: one move, then one aim

Since build 4. Before it a plan was a list of orders paid for with action points (section 13.1).

- A turn has `STEPS_PER_TURN` steps (8). Everyone's step 1 resolves together, then everyone's step 2, and so on.
- A plan has at most one **move** and at most one **aim**, in that order. Either can be left out.
- **Move:** to a tile at most `MOVE_MAX` tiles (6) away along the way. The character walks one tile in each step, from step 1, in any of 8 directions, not diagonally between two blocked tiles. Walking into a closed door opens it, which takes that step.
- **Aim:** at a tile within the range of the gun. It begins in the step after the move ends, or in step 1 without a move. The character turns to the tile as it begins. The gun then takes its `arm` steps to come up, and the cone is armed from the step after those.
- **A move without an aim aims ahead** (since build 5): at the tile as far as the gun reaches in the direction of the last tile walked, or the last tile of the map that way. It arms like any aim. So nobody has to aim by hand after every move, and nobody fires while walking.
- So the shorter the move, the sooner the cone is armed, and the more often it can fire in the turn. Whoever does not move at all is armed first.
- There are no action points, nothing is banked, and there is no order to wait or to turn.

### 2.2 Over the end of a turn

- A cone stays up, or goes on arming, over the end of a turn.
- A plan with no move and no aim keeps it. Nothing has to be pressed, and it costs nothing.
- A move takes it down in step 1. A new aim without a move takes it down too, and arms from the beginning.

### 2.3 What a player sees while planning

- The whole layout of the map. Only characters and the state of doors are hidden.
- Every tile that anyone on the team has a line of sight to, and the enemies on them.
- For each enemy that was seen and is not in sight now: a ghost on the tile where it was last seen, and the steps of its way that the team saw, as a trail. Steps that were not seen are not shown, and pieces are never joined. A ghost lasts through the turn in which its enemy was last seen. From the next turn on it goes as soon as the team sees its tile empty, or sees that enemy again.
- Their own plan, as the server previews it (section 6). The character walks the planned way as a ghost, once whenever the plan changes, with the cone coming up in the step in which it is armed, and then stands where the plan ends. When the turn is played, everyone is back where they started.
- How far a move can go in this turn: the edge of the tiles that it can end on, by the doors that the team knows, drawn while Move is chosen (since build 7).
- Where a shot was heard in the last turn whose shooter nobody of the team saw (section 5.1).
- The plans of teammates in the same way. Nothing of any other team's plan.
- The last action phase again, on request.

## 3. The cone

### 3.1 Its shape

- A cone starts at the character and points at the tile that was aimed at. It reaches as far as the gun does.
- Its width is that of the gun. A tile is in the cone if it is as far to the side of the cone's axis, at most, as the width allows for its distance along the axis: a quarter of a tile for each tile along for a narrow cone (about 14 degrees either side), half a tile for a medium one (27 degrees), a whole tile for a wide one (45 degrees).
- A cone covers only tiles that its owner has a line of sight to at that moment.

### 3.2 Firing

- An armed cone fires at the nearest enemy that is in it, after everyone has moved in that step. Nearest by distance, and by the lowest character number among equals.
- After a shot the gun needs its `cycle` steps before the next: with a cycle of 1 it fires in every step, with 2 in every second one.
- Each shot rolls to hit (section 4.1).
- There is no shot at a tile by hand any more.

### 3.3 Guns

A player picks a gun in the lobby. The guns are data in the config file, and a gun is the first thing that a character carries.

| Gun | Cone | Range | `arm` | `cycle` | Damage | Chance up close, up to, at full range | `loud` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Shotgun | wide | 6 | 1 | 2 | 60 | 95, 3 tiles, 50 | 16 |
| SMG | medium | 10 | 1 | 1 | 25 | 80, 4 tiles, 35 | 12 |
| Rifle | narrow | 16 | 2 | 2 | 50 | 90, 6 tiles, 55 | 20 |

`loud` is how many tiles away a shot of the gun is heard (section 5.1).

## 4. Shots and damage

### 4.1 The roll

Every shot rolls against a chance to hit, in whole percent:

- The gun's chance up close, up to its near range, falling evenly to its chance at full range. Nothing is hit beyond that.
- Less `COVER_PENALTY_PCT` (30) if the target is in cover: the tile next to the target, on the line towards the shooter, is low cover.
- Less `MOVING_PENALTY_PCT` (20) if the target moved in this step.
- Never below `HIT_MIN_PCT` (5) or above `HIT_MAX_PCT` (95).

A hit takes the gun's damage from `HEALTH` (100): two hits of a shotgun or a rifle kill, four of an SMG. Death is meant to be fast to start with, and these numbers are the ones most likely to be tuned.

All rolls come from one generator that is seeded per match and is part of the match state, so a recorded match replays exactly.

### 4.2 What shots do not do yet

- Nothing can be hurt but characters and glass (section 8.2): walls and doors take no damage yet, though that is intended (section 12).
- There are no grenades and no weapons with a splash yet. Grenades are the likely answer to an angle that is held (section 13).
- Characters never hide each other and never stop a shot. Shots never hit one's own team.

## 5. Sight

- A character faces one of 8 directions. It sees the tiles within `SIGHT_ARC_DEG` (180, so the half of the board in front of it and the tiles level with it) up to `SIGHT_RANGE`, along lines of sight. Walls and closed doors end a line. Low cover does not. Its own tile it always sees.
- Moving turns a character the way it goes. Aiming turns it to the tile that it aims at. Nothing else turns anybody, and being shot at does not.
- A line of sight is the same in both directions, but sight is not: whoever is behind somebody sees without being seen.
- Which way a character faces, and which gun it carries, is shown to whoever sees it.
- Hostiles see by the same rule. So one can get behind a sentry, or follow a patrol.
- **A hostile knows no more than a player in its place would, and less:** what it sees in its own arc, what it saw before, and its own health. It shares nothing with other hostiles. A test hands a hostile's planner everything it is given and fails if any of it lies outside that.
- A team sees what any of its living members sees.
- **Hidden information stays on the server.** A client is sent only what its team could see:
  - In the action phase, an enemy is in the playback only for the steps in which somebody of the team had it in sight, after the moves of that step.
  - A shot is shown if the team sees where it came from or where it went. Of the end that the team does not see, nothing is told.
  - The cones of other teams are never shown. One's own team's cones are.
  - Health of enemies is shown while they are in sight.
- A dead player goes on watching with the sight of the team.

### 5.1 Hearing

Since build 5. It is there so that firing is a decision, and so that a fight wakes up whoever is near.

- Every shot is heard by every living character within the `loud` tiles of its gun, measured like the range of a gun. Walls, doors, and the way somebody faces make no difference.
- Whoever hears a shot learns the tile from which it was fired, and nothing else: not who fired, not with what, not at whom.
- A team hears what any of its living members hears. Hostiles hear each for itself, as they see each for itself.
- A player is shown a heard shot only if nobody of the team saw the shooter in that step: a ring on the tile, in the playback as it is fired, and while planning the two turns after, fainter in the second. Then it is gone. Samuel did not notice the rings of build 5, so they are drawn to be seen.
- Hostiles and bots get the same and no more (section 8.3).

## 6. Preview

The server computes every preview, and the client only draws and animates. The rules exist once, in Elixir.

- Whenever a player changes the draft of the plan, the client sends it. The server checks it, keeps it as that player's draft, and answers with the preview of section 2.3. A draft that breaks a rule is refused with the reason, and the draft before it stands.
- A preview is worked out from what the team knows. It takes no account of enemies out of sight, so a way that a hidden enemy blocks previews as free. What really happens is decided when the turn resolves.
- When the planning time runs out, the latest draft counts as it stands.

## 7. Resolving a step

Within one step, in this order:

1. The cones of those who begin a move or a new aim go down.
2. Everyone who is on a way moves at once. Doors that somebody walks into open.
3. Sight is worked out for every team.
4. Every armed cone whose gun is ready fires, at the same time. Damage is added up, and then taken. So two characters can kill each other in the same step.
5. Whoever has no health left is dead, and stays on the board as a body that blocks nothing.
6. Whoever aims and did not move in this step has armed for one step more. A cone whose arming ended in this step is armed from the next one.

Moving at once:

- Two characters who want the same tile in the same step both stay where they are.
- So do two who want to swap tiles.
- A character can move onto a tile that another one leaves in the same step, if that one gets away.
- A character who is stopped ends its move there, and begins to aim in the next step if the plan has an aim.
- Nothing here depends on the number of a character.

## 8. The harness

### 8.1 Rooms

- A room is created on the front page and shared by its link, `/r/<id>`. No accounts: a player is asked for a name once, on entering the first room, and the browser remembers it. The lobby shows it with a way to change it.
- The lobby picks the map, from `MAPS`.
- In the lobby each player joins one of `SQUADS` (four since build 9: A, B, C, D), each of up to `TEAM_SIZE` (4). Anyone can add and remove hostiles, up to `MAX_HOSTILES` (8), each with an archetype.
- Every squad is the enemy of every other squad. Hostiles are one side more. They are enemies of every squad, and do not fight each other.
- So a room can be one person against hostiles, a squad against hostiles, up to four squads against each other, or squads and hostiles.
- Anyone can add **bots** to a squad and remove them, as long as the squad has a place. A bot is a member of its squad like a player: it shares the sight and the hearing of the squad, and its plan is shown to the squad while planning. It carries `BOT_GUN`. What it does is in section 8.3. A match needs at least one player.
- A match starts when everyone in the lobby is Ready, and at least two sides have somebody.
- A match ends when at most one side has anybody alive, or after `MAX_TURNS` (40), which is a draw. Nobody respawns. Afterwards the room is back in the lobby.
- A player who disconnects stays in the match and waits, holding a cone if one is up and can be paid for. Opening the link again in the same browser gives the place back.

### 8.2 The map

Two hand-made maps. `yard01`, 36 x 24 tiles: open ground with low cover, a building of a few rooms with doors, and two or three ways between the ends. And since build 6 `office01`: one floor of a corporate office, with a reception, an open plan of desks, meeting rooms behind glass, corridors, and a server room. It is there to be compared with the yard.

Since build 9 the office is laid out for play first and as an office second. It only has to give the idea of one. It is larger than it was and holds less: wider ways, open floor between groups of furniture, and no room that is only clutter. Furniture stands as it would in an office (a desk faces into its room, not a partition). Desks carry computers, and there are plants, whiteboards, and printers. Every squad starts in a corner of its own, as far from the others as the map allows, and no start is better than another by more than the simulations of section 8.6 can tell.

A map is a data file of tiles, so that maps can later be generated or built by players:

| Tile | Walk | See through | Cover |
| --- | --- | --- | --- |
| Floor | yes | yes | no |
| Wall | no | no | hides everything |
| Low cover | no | yes | yes (section 4.1) |
| Door, closed | opens when walked into | no | hides everything |
| Door, open | yes | yes | no |
| Glass, whole | no | yes | stops every shot |
| Glass, broken | yes | yes | no |

**Glass** is the first thing on a map that can be destroyed. A shot whose line to its target crosses a whole pane breaks the first such pane instead and goes no further: it rolls nothing and hurts nobody. From the next step on the pane is open floor, for walking and for shots. A cone covers the tiles behind glass, since they are seen, so a gun fires at somebody behind a pane and breaks it. A squad knows a pane as it last saw it, like a door.

The office is furnished with things that each have a rule, and with nothing else: desks (with or without a computer), counters, sofas, tables, printers, and plants are low cover; cabinets, pillars, whiteboards, and server racks are walls. Whatever is on the board means something.

It also holds the start tiles of each of the four squads with the direction they face, and `MAX_HOSTILES` posts for hostiles, each with a tile, a direction to face, and a route to patrol. Doors are closed when a match starts, and stay open once opened.

From build 2 on, the format is made for what is to come (sections 10 and 12), though `yard01` stays as it is:

- A map is a list of levels, one above the other, each a grid of characters. `yard01` has one.
- A palette in the map says what each character stands for: a terrain, and at most one object on it.
- Terrains and objects are types in a data file of their own, each with what the rules need (can it be walked on, does it end a line of sight, does it give cover) and what the view needs (how high it stands, its colour). The rows of the table above are the first types. No rule names a type: rules read the properties.

### 8.3 Hostiles

Hostiles follow fixed rules that a player can learn by watching. Each gets only what it sees itself (hostiles do not share sight), and remembers where it last saw an enemy. The same state, memory, and archetype always give the same plan. They plan by the rules of section 2 like anyone.

| Archetype | Rule | What it is there to teach |
| --- | --- | --- |
| Patrol (SMG) | Walks towards one point of its route a turn, at most 5 tiles, and aims along the next piece of it. **In a fight it falls back:** once it has seen an enemy, it walks to the nearest tile from which the place where it saw that enemy cannot be seen, and aims at the corner that it went round. There it holds. If there is no such tile within reach, it stands and aims at the enemy. After `HOSTILE_FORGET_TURNS` without seeing or hearing anybody, it walks on. | Reading a route, being where it does not look, and not walking round the corner that it watches |
| Hunter (shotgun) | Stands at its post and aims the way it faces. With an enemy in sight within 6 tiles, it stands and aims at it. **Otherwise it comes round:** it runs up to 6 tiles towards where it saw one last, by a way that keeps out of sight of that place as long as there is one, stops a tile short, and aims there. Having got there and seen or heard nobody for `HOSTILE_FORGET_TURNS`, it goes back. | Using one's own trail as bait, and watching one's back |
| Bot (`BOT_GUN`), on a squad | With an enemy of the squad in its own line of sight within the range of its gun, it stands and aims at it. With one known but further off or out of sight, it closes in carefully (since build 11, below the table). Otherwise it goes with its squad: it keeps within 2 tiles of where the plan of the nearest living player of its squad ends, and aims a way that neither that player nor a bot before it covers. Its plan is made anew whenever a player of its squad changes a plan. Before a player has planned anything in a turn, a bot does not wait: it plans as if the squad had no player, so that it is seen to go ahead from the first moment, and falls in with the player as soon as there is a plan. A squad without a living player goes on as if it had one: its first bot leads towards the start of the nearest other squad that is in the match, or of the nearest post of a hostile if there is no other squad, and the others go with it. | Nothing. Bots are there to test the game with, and will change: capable teammates, and a squad to play against alone |

**How a bot closes in on an enemy that it knows of** (build 11; before, it ran straight at the place and died arriving). "The place" is where its squad saw or heard the enemy last.

1. **It arrives armed.** It never walks so far that its cone would not be armed by the end of the turn: with the SMG or the shotgun at most 6 tiles, with the rifle at most 5, less if a door is in the way.
2. **It does not step into the open.** Of the tiles within that reach it takes one from which it has a line to the place within the range of its gun, in this order: one with cover towards the place; one at a corner, next to a tile that the place cannot see; and only then open floor. Among equals, the one with the shortest walk.
3. **If no tile in reach has a line,** it goes towards the place by the way on which the fewest tiles are in sight of it, as a hunter does (`BOT_DETOUR_STEPS`), and ends on a tile that the place cannot see, aiming at the corner where somebody coming from there would appear. If no hidden tile brings it closer, it waits.
4. **It lets the enemy come.** If the enemy was last seen walking towards the squad, or is within `BOT_HOLD_RANGE` tiles of walking, the bot does not go to meet it: it takes the best tile by rule 2 within 2 tiles of where it stands, and aims at where the enemy would appear.
5. **Hurt, it backs off.** With health at or below `BOT_RETREAT_HEALTH`, and an enemy that can see it and that it cannot shoot at, it walks to the nearest tile out of sight of the place and aims at the corner it went round. It stays there for `HOSTILE_FORGET_TURNS` turns, firing at whoever comes into its cone, and then goes on like a healthy one.
6. **Squadmates do not stack.** A bot does not end on a tile next to the end of a squadmate's plan if another tile of the same rank is in reach, and a second bot that closes in on the same place prefers a tile whose line to the place comes from a different side.

A bot with an enemy in its own sight and in range still stands and aims at it, before any of these. Then the rules are tried in this order: 5, then 4, then 1 to 3, with 6 applied to whatever tile is chosen. A bot on a player's squad follows them too, so it no longer runs off from its player at the first sight of an enemy.

All of them keep a cone that already covers what they aim at, because a new one would have to arm again. None of them knows that it has killed somebody: it goes on watching the place.

The sentry, a turret that never moved, was removed in build 9 (section 13.1). `HOSTILE_FORGET_TURNS` is 2.

**A shot that is heard** (section 5.1) counts for a hostile as an enemy seen at the tile it came from, if it sees nobody and the shot was not fired by a hostile that it sees. So a patrol stops and aims at it, and a hunter comes round to it. A bot takes what its squad hears in the same way.

Since build 2 every hostile faces a direction and sees only its arc, like anyone:

- A patrol sees ahead as it walks, and can be followed until its route turns back. If what it saw is behind it by the time it stops, it spends a step on turning before it sets its cone.
- A hunter takes notice only of what comes into its arc. Back at its post, it turns the way the post faces.
- Since build 4 they plan like anybody: one move, then one aim, with the gun of their kind. A patrol walks a piece of its route and aims ahead. A hunter runs and aims at where it last saw somebody. What each does exactly is in section 14.
- **Being hurt turns a hostile round.** Since build 5 this hardly ever happens: every gun is heard further than it reaches, so whoever is hit also hears the shot and turns straight to it. The rule is left for a gun that is quieter than its range. A hostile that has lost health, and sees nobody and has seen nobody since, spends the first step of its next turn on turning right round, and waits. Hurt again without seeing anybody, it turns a quarter turn on. After `HOSTILE_FORGET_TURNS` without seeing anybody or being hurt, it faces the way of its post again. So the first shots into a back are free, and the next ones are not.

### 8.4 The view

From build 2 on. Still flat colours and plain boxes: the view is there to read the board.

- The board is a 3D scene seen by a camera without perspective at a fixed angle from above, as in XCOM. Tiles, walls, and cover are boxes.
- The wheel zooms. Dragging or the arrow keys scroll. The view centres on the player's character as a planning phase begins, and a key brings it back there. Since build 9 it starts about a quarter closer than before.
- The view turns in quarter turns, and swings round instead of jumping.
- The action phase plays as one piece, almost like a film, as it did in the FPS: nothing stops between steps, and weapons are seen to fire although a shot hits or misses in an instant.
- An enemy that crossed the squad's sight leaves a faint trail where it was seen, in the playback and while planning after it.
- Zoomed in, a small map in the top right shows the whole board as the squad knows it, with a frame for what is in view. A click on it moves the view.
- A character is a free model that shows which way it faces, tinted by its side. The game is meant to be cyberpunk, and the model should fit that.
- Since build 9 a hostile is a different model from a member of a squad, so that the two are told apart by their shape at the usual zoom, not by a label. Each squad has a colour of its own, the same for everybody who looks and the same in the lobby: A blue, B magenta, C green, D orange. A hostile has none of these.
- Characters move smoothly from tile to tile in the playback, with no stop between two steps of the same walk. A shot is a short tracer with a flash at the muzzle and a mark where it hits, not a line that stands.
- A door is a thin leaf in a frame, and is seen to open.
- Since build 5 the screen is laid out as in the first X-COM games, in HTML over the board:
  - **Bottom centre, one box: the character.** What it holds in each hand (the gun in one, the other empty, as places for an inventory to come), its health and its stats, the steps of the turn as a thin bar (moving, arming, armed), and a grid of buttons for what it can do: Move, Aim, Clear, Ready, and places for actions to come, which are there and switched off. Every button has a key.
  - **Top right: the squad.** Its members with their health, their guns, and who is ready, and the small map, which is always there.
  - **Top left: the round.** The phase, the turn, and the time that is left.
- **A state is never told in words.** It is shown by a shape, a colour, or the pointer of the mouse: a tile that cannot be walked to gives a pointer with a cross, not a line of text. Words are for labels and for the lobby.
- **A cone has two strengths, and no other sign** (since build 9): at half strength it is not armed, at full strength it is. In the playback it goes from half to full in the step in which it is armed. A character holds its gun low until its cone is armed.
- Since build 8 what lies on the tiles follows one convention, chosen by Samuel from pictures of his own matches in four styles (`docs/playtests/renders/`): **blue is movement, yellow is firing, red is what is known of enemies.** Each is a see-through fill on the floor tiles with no outline, and scenery carries no lines.
  - Only the layer of what the player is doing is drawn. While Move is chosen: the tiles that a move can reach, faintly, and the planned way stronger. While Aim is chosen: the cone, and of the way only its end. After Ready: way and cone together.
  - While planning, a cone shows what it will be at the end of the turn: full strength if it will be armed by then, half if not. Both are the same yellow.
  - While aiming, the cone that a click would set is shown under the pointer at half strength, so that a cone which covers nothing is seen before it is set.
  - A squadmate or a bot shows its figure where its plan ends and a short wedge for the way it will aim, not its way and its whole cone.
  - Every enemy in sight stands on a red tile. Ghosts, trails, and heard shots are red.
  - Floor that the squad has no line of sight to is dimmed.
  - The chance to hit is shown only for the tile under the pointer.
- Moving the pointer to the edge of the window scrolls the view.
- The hand in the box shows the gun as a picture only. Its numbers are in a tooltip.
- The office is drawn in black and dark greys with amber, flat, without textures, after Deus Ex: Human Revolution. Furniture is free models under a public-domain licence. Glass is a pane that one sees through, and is seen to break.
- What kind a character is, is shown to whoever sees it.
- A click on a tile is the move; the click after it is the aim.
- A wall that would hide something turns see-through. It is not cut down.
- A cone that is planned, and one that is up, stays drawn.
- `W`, `A`, `S`, `D` scroll the view, like the arrow keys.
- While planning, each teammate's plan is drawn as its way.

### 8.5 Recorded matches

Every match is recorded: the constants, the map, the seed, everyone's plan for every turn, and a hash of the state after each turn. That is enough to play it again exactly, and a test does so. Records are rows in Postgres, which is the only thing the harness stores. There is no viewer.

As in the FPS, the records are demos that anyone can fetch:

- `/demos` lists the recorded matches, newest first, and each can be downloaded as a JSON file. There is no password.
- A demo names the version of its format, and the build (the git commit) that recorded it. It plays again exactly only on that build, or on one with the same rules.
- Names of players are not in a demo.

### 8.6 Simulations

Since build 9. `just sim` plays whole matches with nobody at the controls and adds up what happened, to see whether the guns and the maps are balanced before Samuel has to find out by playing.

- Every squad is made of bots, which plan by the rule of section 8.3, through the same functions as in a room. Hostiles can be added. Nothing is drawn and nothing is stored.
- A run names a map, the guns of each squad, the hostiles, and how many matches. Match `n` of a run always has the same seed, so a run can be repeated exactly.
- It reports, as tables: how often each squad won and how often the match was a draw, by the corner it started in; for each gun its shots, hits, damage, and kills, and from how far it killed; how long matches lasted; and how many characters never fired.
- **What it can and cannot say.** Bots walk at each other and stop at the first line they get. So a run says whether a gun or a corner wins more than its share when everybody plays that way. It says nothing about whether a match is fun, or about what a player who reads the other side can do. Numbers are changed by Samuel, with a run as one of the reasons.

## 9. Tunable constants

Every value below lives in one config file, `config/config.exs`, under its name in lower case. Changing one must not require touching code. The first table is passed into the rules and stored with each recorded match. The second belongs to rooms and the client.

| Constant | Start value | Meaning |
| --- | --- | --- |
| `STEPS_PER_TURN` | 8 | Steps in a turn |
| `MOVE_MAX` | 6 | Tiles that a move covers at most |
| `HEALTH` | 100 | Health of a character |
| `GUNS` | section 3.3 | For each gun: cone, range, `arm`, `cycle`, damage, the three numbers of its chance to hit, and `loud` |
| `BOT_GUN` | SMG | What a bot on a squad carries |
| `HUNTER_DETOUR_STEPS` | 3 | How many steps more a hunter counts for each tile of its way that is in sight of the place it goes to. 0 goes straight |
| `BOT_DETOUR_STEPS` | 3 | The same for a bot that closes in on an enemy |
| `BOT_HOLD_RANGE` | 8 | Tiles of walking within which a bot waits for a known enemy instead of going to meet it |
| `BOT_RETREAT_HEALTH` | 50 | Health at or below which a bot backs off out of sight |
| `PATROL_MOVE` | 5 | Tiles that a patrol walks in a turn at most |
| `DEFAULT_GUN` | SMG | What a player carries who did not pick |
| `PATROL_GUN`, `HUNTER_GUN` | SMG, shotgun | What the hostiles carry |
| `SIGHT_RANGE` | 18 | Tiles that a character sees |
| `SIGHT_ARC_DEG` | 180 | Width of the arc that a character sees, around the direction it faces. 360 sees all round |
| `COVER_PENALTY_PCT` | 30 | Taken off for a target in cover |
| `MOVING_PENALTY_PCT` | 20 | Taken off for a target that moved in the step |
| `HIT_MIN_PCT`, `HIT_MAX_PCT` | 5, 95 | Bounds of the chance to hit |
| `HOSTILE_FORGET_TURNS` | 2 | Turns without seeing anybody after which a hostile goes back to what it did |

| Constant | Start value | Meaning |
| --- | --- | --- |
| `PLANNING_SECONDS` | 30 | Upper bound on the planning phase. 0 means no limit |
| `PLAYBACK_STEP_MS` | 500 | Wall-clock time to show one step |
| `TEAM_SIZE` | 4 | Players in a squad |
| `SQUADS` | A, B, C, D | The squads of a room. A map has start tiles for each. It is kept with the constants of the rules in the config, because recorded matches need it too |
| `MAX_HOSTILES` | 8 | Hostiles in a room |
| `MAX_TURNS` | 40 | Turns after which a match is a draw |
| `EMPTY_ROOM_TTL_SECONDS` | 300 | How long a room stays open with nobody connected |
| `MAPS` | `yard01`, `office01` | The maps that a lobby can pick. The first is picked to start with |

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
- **A character alone is blind behind.** It turns only by moving or aiming. Whether 180 degrees is the right arc is for play to show. `SIGHT_ARC_DEG` is the lever, and 360 sees all round.
- **Standing still is strong.** Since build 4 whoever stays is armed first and for nothing, and nothing pulls anybody out. Extraction as an objective and grenades are agreed as the answers, and come later. Until then expect standoffs.
- **The core is not nailed yet.** Samuel after build 3: it needs more iterating. One move and one aim is the second try at it. After build 4: he planned by a rough idea of where the enemy was, not by a guess about what it would do, and a flank that he tried did not work.
- **The bots did the fighting.** In Samuel's match on build 5 his two bots killed a patrol and two hunters in three turns, and he fired three shots in twelve. He wants them capable; whether a player still has anything to decide beside them is for play to show.
- **Art has begun.** The brief ruled out art beyond what reads the board. Samuel asked for an office after build 5. The line drawn: only things with a rule, flat colours, free models.
- **Hostiles were turrets.** In his first match on build 4 three of four never left their posts. Build 5 answers with hearing and with what a patrol and a hunter do in a fight. Whether they read as opponents now is for play to show.
- **A hostile does not show what it believes,** and there is nothing to distract it with. Both were offered after build 4 and put off.
- **Cover and a moving target already lower the chance to hit** (section 4.1). Samuel expects more of both later.
- **Samuel's server is small** (1 GB, one CPU, no swap). A deploy stalls the site for minutes. To resize it or to add swap is his to decide.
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
|A plan of up to 8 orders paid for with action points, with waiting, turning on the spot, and shots at a tile|Samuel: one move and one aim feels better and is simpler. The timing stays, in how soon one stops|
|Banked points, and sprinting with them|Went with the action points. To come back if it makes sense|
|Three widths of cone to choose from, each with its price|The gun decides the cone|
|Upkeep for a cone, and a switch to hold it|Confusing. A cone stays up until its owner moves or aims anew|
|Walls that are cut down to a rim in front of what they hide|Samuel did not like them moving. They turn see-through|
|A plan that walks again and again while planning|Confusing: Samuel could not tell what it said. It walks once when it changes|
|A tint on what the plan would leave in sight, cones of squadmates filled, and chances on every tile of a cone|Too much lay on the tiles at once|
|Words for states: the plan as a sentence, "Holding your aim", refusals|Samuel: a state is shown, not told|
|A bot's plan fixed as planning begins|Samuel: bots should react to what he does|
|The name asked for on the front page and again in the lobby|Asked once|
|A bot that stood still until its player had planned|Samuel could not see what the bots were planning. They plan ahead and then react|
|The walk of a plan played again when only the aim changed|Samuel: aiming after a move should not start the walk again|
|Outlines: the edge of the reach, cones as outlines, dashed outlines for what a click would do, white wireframes on see-through walls|Samuel: lots of lines everywhere, hard to tell where one can go from what is scenery. One moment of his match drew 306 line segments. Fills in three colours instead|
|Ways and whole cones of squadmates and bots on the board|Too much at once. Where each ends and which way it aims|
|The sentry: a hostile that never moved, drawn as a turret|Samuel: remove the turrets. Hostiles that stood at their posts were his complaint since build 4|
|Two colours of cone while planning (lemon for one armed in time, olive for one that is late), and a fill that grew outwards while arming|Samuel: one cone, at half strength until it is locked, then at full|
|A hostile as the same model as a squad member, tinted red|Samuel could not tell the enemy squad from the hostiles. In his match on build 8 he took the patrol that killed him for a player of the other squad|
|An office laid out like an office: rows of cubicles, desks against partitions|Cluttered, and some of it made no sense. Laid out for play, with the idea of an office|
|The view gliding to a shot that is heard, in the playback|Built in build 9 at Samuel's "maybe". He played two matches and did not see it happen, and does not think it is needed|
|A bot that ran straight at a known enemy and stopped at the first tile with a line|Samuel: the bots really rush towards the others when they discover them. In his two matches on build 9 half the board was dead by turn 4, mostly bots that arrived unarmed in the open|

### 13.2 Measured

Build 9, on `office01` with 16 squad members and 8 hostiles, medians: resolving a turn 1.04 ms, a preview 0.43 ms, the plans of a squad of four bots 0.55 ms, a squad's view with its playback 2.48 ms. Elixir is still fast enough by a wide margin.

**Elixir is fast enough for these rules.** `just bench`, on `yard01` with 16 characters (two squads of four and eight hostiles), 40 turns from the middle of a match with about 21 shots each, in Docker on this Mac:

| What | Median | 99th percentile | Memory |
| --- | --- | --- | --- |
| Resolving a turn | 0.40 ms | 0.94 ms | 1.0 MB |
| A preview (a walk and a cone) | 0.16 ms (0.31 ms since build 4) | 0.35 ms | 266 kB |
| A hostile's plan | 2.3 µs | 113 µs | 6 kB |
| A squad's view of a turn, with its playback | 2.3 ms | 5.5 ms | 5.5 MB |

On `office01` with 16 characters, in build 6: resolving a turn 0.60 ms, a preview 0.31 ms, the plans of a squad's bots 0.86 ms (made again on every change of a player's plan), a squad's view with its playback 1.79 ms, all medians.

A preview on every change of a plan is therefore no load to speak of: one core answers about 6,000 a second. Not measured: the round trip over a real network, and larger maps, whose cost grows with the number of tiles in sight.

## 14. Decisions made while writing this spec

These were not asked in the interview. Each is a starting position and can be changed.

Rules:

- A cone covers only what its owner sees, not what the team sees.
- Moves in 8 directions at the same cost. No move diagonally between two blocked tiles.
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
- All rule arithmetic is in whole numbers. Ranges are straight-line distances between tile centres, and the fall of the chance to hit counts in tenths of a tile, rounded down.
- A way is the shortest that the squad knows of. A closed door counts as two steps, and characters in sight are walked round where that is possible.
- A line of sight that runs exactly between two tiles passes if either is open, and is blocked between two blocking tiles that touch at a corner. For cover, such a line counts if either tile is low cover.
- Bodies are remembered once seen. Whoever dies in a step still sees in that step.
- Among several enemies a hostile picks one in sight, then the one seen latest, the nearest, and the lowest number. A hunter that has arrived, or cannot get closer, goes home after `HOSTILE_FORGET_TURNS`, at 6 tiles a turn. The 5 and 6 tiles a turn of patrols and hunters are in the code, not in the config.
- A squad is never told the archetype of a hostile.

Build 4, one move and one aim:

- The three guns and all their numbers are a first guess.
- `MOVE_MAX` is 6 of 8 steps, so that even the longest move leaves time to begin to aim.
- Arming goes on over the end of a turn, so a long move with a slow gun is armed early in the next turn, if its owner stays.
- A new aim without a move arms from the beginning. There is no quick re-aim.
- A character that is stopped on its way ends its move there.
- An objective (extraction) and grenades are agreed and come later. Until then standing still is strong: whoever stays is armed first, and for nothing.
- A move to one's own tile is no move. A move with doors that takes all 8 steps begins to aim in step 1 of the next turn.
- A door that somebody else opened first costs no step.
- The wait of a gun between two shots carries over turns and new aims.
- A patrol's 5 tiles a turn is in the code, not yet in the config.
- In the client, Aim is chosen as soon as a move is clicked. A new move that puts the old aim out of range is sent without the aim.
- A plan without a move keeps the solid figure; only a planned move is walked as a ghost. A cone that the plan takes down is not drawn while planning.
- The label of an enemy in sight names its gun.
- The version of the demo format is 2. Older demos do not play on these rules.

Build 5:

- A move without an aim aims ahead. Samuel asked whether that fires while walking (it does not) and did not choose; it is built as the default, and is one rule to take out.
- A heard shot gives the exact tile. Samuel asked for hearing for players and bots, by the gun, and left open how it is shown: a ring on the tile.
- The `loud` of each gun is a first guess, a little more than it reaches.
- A patrol falls back out of sight, and a hunter comes round out of sight. "Retreat" means to break the line of sight; no hostile looks for low cover yet.
- A hunter does not keep out of sight at any price. Taken by the word, it walked up to 54 tiles on `yard01` to save a few in view, which looked like running away. Each tile in view counts as `HUNTER_DETOUR_STEPS` steps more: over 250 cases its way is 11 tiles with 6 in view, against 10 with 9 straight.
- Bots on a squad share its sight and hearing, unlike hostiles, as a player on it would. Their plan for a turn is made as planning begins, and shown to the squad.
- For a hostile, seeing beats hearing: a heard shot counts only if it saw no enemy in that turn. Of several shots the latest counts, then the nearest.
- A patrol that has fallen back aims at the tile where somebody coming from the enemy's last place would appear, not back at the tile it walked from. It keeps its corner while the enemy is in its cone, or while the shot that it heard came from out of its view.
- A bot drops a heard shot after `HOSTILE_FORGET_TURNS`, and takes no notice of enemies that its squad knows to be dead. With no player of its squad alive it still fights, and otherwise stays where it is. Bots of one squad keep off the tiles where earlier ones will end.
- A bot first ran right up to an enemy, and at least one died of it in each of three matches that were printed. It stops as soon as it has a line within range.
- Adding or removing a bot takes back everyone's Ready in the lobby.
- Once every player is dead and bots fight on, the turns follow each other without a planning time.
- A move that ends at the edge of a map without walls around it has no tile to aim ahead at, and gets no cone. `yard01` has walls all round.
- **Shots carry over much of `yard01`.** In printed matches patrols often stopped and aimed through walls at far shots. `loud` is the first thing to lower if hostiles still stand about.
- Ready is in the box of the character, with the other buttons, though it belongs to the round: it is the button pressed most, and the mouse is there.
- The clock moved from the top middle to the top left, with the rest of the round, as Samuel's layout says.
- The kind of a character is sent to whoever sees it, so that a sentry can be drawn as a turret. Before, a hostile's kind was only to be guessed from its gun.
- The version of the demo format is 3, for bots in the roster.
- On the page: the phase is a shape (two bars for planning, a triangle for action, a square for over). A squad member has a ring while planning, a tick when ready, and a cross when dead. Ready keeps its label and lights up when pressed. The outcome is a label, "Winner: Squad A".
- Five places for actions to come are in the box and switched off: Grenade, Reload, Crouch, Use, Inventory.
- On the board: the plans of the squad loop together over the length of a whole turn, so a short plan stands for a while before it starts again. Pointing at a step in the bar holds them at that step. A ghost of an enemy gets fainter with each turn since it was seen. A bot has a lime band round its helmet. A heard shot is a pink ring.
- The squad's own shots still show their chance as a number. It is a number and not a state, and stays until Samuel says otherwise.
- There are four browser tests: one turn, a match of two players over several turns with a reload, the race of Ready against an order, and two turns with a bot. After a reload in the middle of a turn the match test takes the page coming back in the next turn as right.

Build 6:

- Glass stops a shot and breaks; a broken pane is open floor. Samuel chose this over glass that shots pass and over no glass.
- `office01` is a second map, and `yard01` stays to compare. The lobby picks.
- Furniture is only what has a rule. No plants, screens, or lights.
- A squad of bots without a player is led by its first bot towards the start of the other squad.
- A bot aims a way that its player does not cover, and not the way the player faces, as in build 5.
- A heard shot stays for two planning phases, not one.
- The pointer at the edge of the window scrolls, but not while it is over one of the boxes.
- A leading bot that has reached the other squad's start and knows of no enemy goes on: to each post of a hostile, nearest first, then to its own start, and round again. In a scripted match it had stayed there, and the last two characters never met.
- Whoever breaks a pane knows that it is broken, also when its tile is out of its line of sight. A shot that breaks glass shows a chance of 0.
- A bot aims the uncovered way that shows it the most tiles it does not see yet, and keeps out of the cones of every player of its squad. It keeps its move out of the planned steps of its squad, so that it never stops a player.
- If a player disconnects with a plan drafted, the bots go by that plan for the turn.
- A blank new name keeps the old one. Picking the map that is picked already takes back nobody's Ready.
- The office has wall and door types of its own, so that the yard keeps its colours.
- A squad's own cones are drawn from the doors and panes that the squad knows, not from their true state. In 16 of 560 turns replayed on `yard01` that changed what a squad was shown.
- In `office01` a tile sees 64 others on average with the doors open, against 114 in `yard01`.

Build 7:

- Before its player has planned, a bot goes where a squad without a player would go (towards the other squad's start, then round the posts). Samuel asked that bots plan and move ahead of him and then react; where "ahead" is was not said.
- As soon as a player's plan has a move or an aim, the bots go with it as in build 6. A plan that is cleared again puts them back to going ahead.
- The reach of a move is drawn as an edge, not as a fill, and only while Move is chosen, so that the tiles stay clear.
- The reach is only the outer edge, in the blue of a moving step, and is not on the small map, where it tangled with the frame of the view.
- A move to one's own tile counts as no plan, so the bots go on ahead. With several players, one plan is enough for the bots to follow. Ready without a plan leaves them going ahead.
- Bots that go ahead head for the posts of hostiles, which shows a player where posts are, though not whether anybody holds one.
- **The large shapes that Samuel saw in build 6** were the gun of a character found dead, drawn at the raw size of its model: the server does not say which gun a body carried, and the board scaled the gun only once it knew. A gun that nobody saw is not drawn now. It was reproduced from his demo (`docs/playtests/`), where it starts in turn 13, and a browser test guards it. The same hunt found that every figure removed left 9 textures behind; over his 19 turns they grew from 27 to 234. That is fixed too.
- Six browser tests now: the five of build 6, and the body.

Build 8:

- Samuel chose style C of the study. Four changes that the study itself recommended are built with it: the cone under the pointer while aiming, a red tile under every enemy in sight, stronger wedges for squadmates, and unseen floor a little lighter. He was shown them with the recommendation and answered "go with C".
- One colour for each tile: where two fills meet, the later one replaces the earlier, because blue and yellow mixed to grey.
- The yellow of cones is a lemon, away from the amber of doors.
- The other three styles and the switch between them are deleted.
- A cone that covers no tile shows as one grey tile, under the pointer and once it is set.
- With Move chosen, a tile beyond the reach turns grey under the pointer, and the tile where the shortened move would end turns bright.
- The player's own cone lies over a squadmate's wedge, so a wedge inside it is not seen. The other way round, the wedge made part of a late cone look armed.
- The void outside the map is nearly black, so that the lighter unseen floor stands apart from it.
- The rings of a heard shot are still lines while a turn plays. They are short, and filled discs would cover much of the board.
- Not looked at in a picture: a squad of two players, and the view after Ready.

Build 9:

- **Walking through others was blocked already** (section 7), and stays as it is: nobody enters a tile whose occupant does not leave it in the same step, two who want one tile both stop, and two who want to swap both stop. Samuel's match on build 8 has no step in which two characters shared a tile. What it can look like: a character may enter a tile in the step in which another leaves it, and one may pass another diagonally.
- Four squads, each the enemy of each. A match still ends when at most one side has anybody alive. No alliances.
- The colours of the squads are fixed, not relative to who looks. Every enemy in sight still stands on a red tile, whatever its squad.
- "100% opacity" for an armed cone is read as full strength, not as a fill that hides the floor: a red tile under an enemy must still be seen through it.
- Demos get format 4. Those of builds 6 to 8 stay in `docs/playtests/` and can be downloaded, and no longer play.
- A plant and a printer are low cover, a whiteboard is a wall. A computer changes nothing about its desk.
- `yard01` gets starts for four squads and loses nothing else.
- The office is 44 x 30. Its four corners have the same walls, distances, and ways out, and differ in furniture. With its doors open a tile of it sees more tiles than one of the yard does, so it is no longer the map of short sight.
- Cubicle walls are gone as a type: the new office has none. A table is low cover.
- No free whiteboard was found, so it is built from boxes, as are tables and keyboards.
- In the yard squads C and D start at the middle of the long sides, between A and B.
- A bot without a living player goes for the nearest start of another squad by a straight line, then the next, then the posts, and skips a squad that it knows to be dead to the last.
- The hostile is "Robot Enemy" by Quaternius, dark, with a red eye. Patrol and hunter share it and differ by label and gun.
- Wedges of squadmates stay yellow, not the colour of the squad: yellow is firing.
- An enemy's tile inside a cone is fully red, not mixed with the yellow.
- The view is closer by a quarter: a tile is 80 pixels, not 64.
- In the lobby, players without a squad are listed under the four columns.
- Seven browser tests now: the six of build 8 and one with four squads, seen from squad C.
- **What the first simulations say** (200 matches a run, bots only, section 8.6; the tables are in the report of build 9):
  - The rifle beats the SMG and the SMG beats the shotgun, on both maps and from either end: rifles against SMGs won 100 of 100 in the yard and 90 of 100 in the office, and shotguns never beat rifles. Bots walk at each other in the open, which is the best case for range, so this is an upper bound on how far ahead the rifle is. No number was changed.
  - The four corners of the office are within about 3.5 points of each other over 2000 matches.
  - The yard is not fair with four squads: which start wins depends on the gun, and with rifles C and D win 1 in 100. It was made for two.
  - Every match of a run begins the same, since bots only differ once a shot has rolled. A run is one opening played many times.

Build 11:

- Samuel asked for smarter bots that do not rush. What "smarter" means was not asked: six rules in section 8.3, each one a thing a careful player does (arrive armed, use cover and corners, come round out of sight, let the enemy come, back off when hurt, do not bunch up). They are fixed rules, so a bot can still be read and baited.
- Hostiles are left as they are.
- How it is judged before he plays: by `just sim` against the numbers of build 9 (office, four squads of four SMGs: median 7 turns, first shot in turn 2). Matches should last longer and fewer characters should die in the step in which they arrive, without more than a few matches in a hundred running to turn 40.
- **What came of it** (office, 200 matches, before and after): with four squads of SMGs the median match went from 7 turns to 12, and 9.1 of 16 were alive after turn 3 instead of 4.3. Deaths of a character that had just walked and was not armed fell from 5.2 % to 1.9 %. No match reached turn 40. Two squads of SMGs got shorter, 14 turns to 8. The first shot is still in turn 2 with four squads.
- **What still rushes:** squads that know of nobody walk 6 tiles a turn in the open and meet within range, and then stand and shoot. About 85 % of deaths in SMG against SMG come in such a turn. That walk before contact was not part of what was asked and is unchanged.
- A hurt bot backs off only from an enemy that it cannot shoot at, and only for `HOSTILE_FORGET_TURNS`. Backing off first, as the rule was written, left 11.5 % of matches at turn 40.
- "Armed by the end of the turn" allows 6 tiles with the SMG, not 5: armed from step 8. One tile less made the bots weaker in the office.
- "Walking towards the squad" is: seen closer to a member of the squad than the time before. A corner is a tile one step from a tile that the place cannot see.
- Careful bots change the balance of guns among bots: shotguns now lose to SMGs nearly always (they must cross the last tiles to an enemy that waits), and rifles against SMGs went from 90 % to 70 % from one corner. With four hostiles in the office, the hostiles win 64 % against four squads of bots, up from 42 %.
- In the yard, waiting is worse for a bot than in the office. `BOT_HOLD_RANGE` is the first number to try.
- Demos get format 5, since the constants changed. Those of build 9 no longer play.

Facing, in build 2:

- The arc is 180 degrees to start with: everything that is not behind the character.
- A character who is stopped on its way keeps the direction of its last step that worked.
- Being shot at does not turn anybody, and tells nothing but what the playback shows.
- The seed of a match shuffles which archetype stands at which post, so that the list in the lobby does not tell which `H` is which.
- Opening a door turns the character to it.
- The edges of the arc count as inside. The arc can be 90, 180, 270, or 360 degrees.
- A hostile that is hurt and sees nobody turns round (section 8.3). The FPS had the same rule for its bots. Players are not turned by anything.
- A character that is stopped by somebody it does not see is told only that it was stopped.
- In the view, a block that would hide a character, a ghost, a body, the end of a plan, or the tile under the mouse is cut down to a low rim. The camera does not follow the playback.
- The model of a character is "SWAT", and its gun "Scifi Smg", both by Quaternius under CC0, from poly.pizza. The character of the Cyberpunk Game Kit looked like a robot again.
- A shot is shown halfway through its step. Health in the panel changes when the turn has played, not during it.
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
