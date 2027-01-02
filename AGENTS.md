# Repository Guidelines

> **State of the repo.** The first playable and build 2 of `SPEC.md` section 10 exist, with the rules of build 4 (section 14): a plan is one move and one aim, and the guns are data in `config/config.exs` (`Tactics.Sim`), rooms with a lobby and the turn loop (`Tactics.Rooms`), recorded matches (`Tactics.Matches`, one table) that anyone can download as demos (`/demos`, format 4; older ones cannot be played again), the front page and the room page, the board as a 3D scene (the hook in `assets/js/board/`, the model in `priv/static/models/`), the map `yard01` with its types of terrain and objects (`priv/types.json`), the static checks, browser tests, `just bench`, and the production image with the workflows that deploy it and roll it back. The map format has levels, but the loader takes maps of one level only. Not built: height, which is a second level on a map, and everything in `SPEC.md` section 11, a viewer for recorded matches among it. Update this file when reality differs, and keep this note true: list what exists and what does not.

## Project Overview

An exploration of a simultaneous-turn tactics game on a grid, drawn in an isometric view, played in a browser. Players each control one character, plan a turn of 8 steps at the same time, and all plans resolve together step by step. The first playable is a combat harness: two maps, rooms of up to four squads joined by link, and two kinds of computer-controlled hostiles.

`SPEC.md` is the source of truth for rules, constants, scope, and build order. Read it before any gameplay work. Section 11 lists what is out of scope; do not build those things. Section 10 gives the build order. Section 14 lists decisions that were made without asking the owner; add to it whenever you make one.

This is an exploration. Most of it will be thrown away. Build what the spec asks for, plainly, and do not polish.

## Who does what

- Samuel designs the game and plays every build. Game design decisions are his.
- The coordinator interviews him, owns `SPEC.md` and `AGENTS.md`, cuts work into slices, and checks what comes back.
- Subagents write all code, tests, and build setup. If a rule in `SPEC.md` is unclear or cannot work as written, say so in your report instead of inventing a rule. If you have to decide something small to go on, decide, and list it in your report so that it goes into section 14.

## Architecture & Data Flow

| Part | Tech | Role |
| --- | --- | --- |
| Rules | Plain Elixir, the `Tactics.Sim` context | All game rules: plans, steps, movement, sight, cones, shots, hostiles, previews, and what each team is shown. Pure and deterministic |
| Rooms | Elixir processes, the `Tactics.Rooms` context | Lobby, phase timers, drafts, calling the rules, sending each player their team's view |
| Records | Ecto and Postgres, the `Tactics.Matches` context | Recorded matches, and demos made from them |
| Web | Phoenix LiveView, one canvas hook in TypeScript | Pages, lobby, HUD, the board, planning input, playback |

One turn:

```mermaid
sequenceDiagram
  participant C as Client (LiveView + canvas hook)
  participant R as Room process
  participant S as Tactics.Sim (pure)
  Note over C: Planning
  C->>R: draft plan, on every change
  R->>S: plan(state, character, draft)
  S-->>R: preview, or the reason it is refused
  R-->>C: preview
  Note over R: all Ready, or PLANNING_SECONDS elapsed
  R->>S: hostile_plan(state, hostile, memory) for each hostile
  R->>S: resolve(state, all plans)
  S-->>R: new state, trace per step, state hash
  R->>S: trace_view(state before, trace, squad), view(state, squad)
  R-->>C: only what this team saw
  Note over C: Action: play the steps back
  R->>R: append the turn (plans + hash) to the record
```

`docs/wire.md` fixes what crosses the boundaries between the rooms, the pages, the canvas hook, and the records, and the format of a demo. Change it together with the code on both sides.

Architectural rules that must hold:

- **The rules exist once.** Every game rule is in `Tactics.Sim`. Never reimplement one in a room, a LiveView, or TypeScript. The client draws what it is sent and sends plans. It works out nothing: not a path, not a cost, not a line of sight, not a chance to hit. If the client needs a number, the preview carries it.
- **The rules are pure.** `Tactics.Sim` has no processes, no clock, no I/O, no database, and no host randomness. State in, state out. All randomness comes from one generator that is seeded per match and kept in the match state. Iterate maps and sets in a defined order (sort keys first) wherever the order can change a result. Use whole numbers only: no floats in any rule.
- **Determinism.** The same constants, map, seed, and plans always give the same states and hashes. A test replays a recorded match and compares the hash of every turn.
- **Server authority.** The only thing a client sends that affects a match is its plan. The server checks every draft against the rules and the state its turn starts from. The rest is about the room: name, side, ready, adding and removing hostiles.
- **Hidden information stays on the server.** A client is sent only what its team could see (`SPEC.md` section 5). One function of `Tactics.Sim` makes a team's view of a state and of a trace, and everything that goes to a client passes through it. Never put the full state or trace into a socket's assigns, a `push_event`, or a PubSub message that more than one team receives. Send to each player separately. Previews are worked out from the team's knowledge, never from the full state.
- **Hostiles are rules.** A hostile's plan is a pure function of what that hostile sees, its archetype, and its memory. Never hand the full state to the code that plans for one. The room keeps the memory and never looks inside.
- **Tunables are data.** Every constant in `SPEC.md` section 9 lives in `config/config.exs`. Never hardcode one in Elixir or TypeScript. The constants of the rules are read once at the start of a match, passed down as an argument, and stored in the record.
- **Maps are data.** A map is a file under `priv/maps/`. No rule names a map or a tile position.
- **Rooms sequence, rules decide.** A room process owns timers, drafts, and the match state, and calls `Tactics.Sim`. No game logic in it.
- **Postgres holds records only,** for now. Rooms live in memory. `Tactics.Matches` is the only module that calls the repo, except for `Tactics.Release`, which runs the migrations in production.

## Development Commands

Every command goes through `just`, which runs it in Docker. The host runs only `git`, `just`, `docker`, `gh`, and `curl`. Never run `mix`, `elixir`, `node`, or `npm` on it. Put every new command in the root `justfile`. `mise` pins `just` and nothing else.

The recipes, to be kept true here:

```sh
mise install        # install just
just install        # build the dev image, fetch dependencies, create the database; again when a dependency changed
just build          # rebuild the dev image
just start          # run pending migrations, then the server on http://localhost:4010
just stop           # stop and remove every container; the data stays
just test           # Elixir tests; takes a path, or path:line
just e2e            # the browser tests against the production image, in Docker; takes arguments for playwright
just check          # every static check; must pass before work is finished
just test-all       # test and e2e
just shell          # a shell in the dev container
just image          # build the production image
just image-smoke    # build it, run it with a database of its own, and check what it serves
just deploy <sha>   # for GitHub Actions only, see "Deployment"
```

`just bench` times a turn, a preview, a hostile's plan, and a squad's view (`SPEC.md` section 13.2 has the last numbers).

`just sim` plays whole matches of bots on every core, without a room or the database, and prints as Markdown who won and what each gun did (`SPEC.md` section 8.6). Without arguments it explains itself. Match `n` of a run always has the seed `n`, so a run repeats exactly on the same rules and maps; name the commit of both when you quote numbers. For example `just sim --map office01 --a smg,smg,rifle --b shotgun,shotgun,shotgun`, with `--hostiles patrol,hunter` and `--matches 2000` if wanted.

`just check` runs the checks listed under "Code quality", the cheap ones first, and stops at the first that fails. The audits need the network, and can fail without a change here when an advisory is published. The first run takes longer, because Dialyzer builds its cache.

`just image-smoke` uses `compose.image.yaml`, and `just e2e` uses `compose.e2e.yaml`. Each is a Compose project of its own, which publishes no port and leaves the dev containers and their data alone.

`just e2e` builds the image from the working tree once, before the tests start, so you can edit, compile, check, and test beside it. Never point the browser tests at the dev server: it reloads the page when a file under `assets/` or `lib/tactics_web/` changes, in the middle of a test.

To find a browser test that fails now and then, run `just e2e --repeat-each 30 --workers 4`, with `just check` and `just test` beside it for load. Each failure leaves a trace, a screenshot, and the log of the server in `e2e/test-results/`, until the next run. There are no retries, on purpose.

The host port is 4010, because another project on this machine uses 4000. Inside the containers the server listens on 4000.

## Deployment

Settings, environment variables, and rollback are in the "Deploy" section of `README.md`.

- **A push to `main` deploys,** unless it changes only Markdown files. GitHub Actions builds the root `Dockerfile`, pushes the image to GHCR, and tells Coolify to run it.
- **Do not push while the owner plays.** Every deploy closes all rooms and ends their matches. Recorded matches are in Postgres and survive.
- **After a push,** wait for the CD run (`gh run watch`). It fails if the site does not answer `ok` on `/health/live`.
- **`just deploy <sha>` is for the GitHub Actions runner,** and uses `curl` and `jq` there. To deploy or roll back by hand, run the CD or Rollback workflow.
- **CI runs no tests or checks.** Run them here before you push, and `just image-smoke` after a change to the image, the configuration, or the dependencies.
- **Migrations run at every start of the container,** before the server, and a failing one stops it. The old container still runs then, so a migration must leave a schema that the previous commit can use.
- **One instance only,** because rooms live in memory.
- **The image is named after the repository,** in lower case. `.github/workflows/cd.yml` and `scripts/deploy.sh` both derive it from `GITHUB_REPOSITORY`; do not write it out.
- **What the workflows need:** the Actions secret `COOLIFY_TOKEN` and the variables `COOLIFY_APP_UUID` and `DEPLOY_HOST`.
- **Where it runs:** https://mvp-isometric.richardson.co.nz, on the server `personal` of the Coolify team "Samuel Richardson", next to the FPS prototype. The team "Vodon" is unrelated; never touch it. The repository is `Rodeoclash/mvp_tactics`.
- **The server is small:** 1 GB of memory, one CPU, no swap (measured 1 January 2027). A deploy runs the old and the new container side by side, and with everything else on the server that filled the memory: deploys took 4 to 15 minutes and the site did not answer for minutes. The FPS prototype (`fps-game-mvp`) was stopped in Coolify for that reason, on the owner's word. Do not start it again without asking.

| File | What it is |
| --- | --- |
| `Dockerfile` | Production image, built by GitHub Actions and run by Coolify |
| `rel/overlays/bin/server` | What the image starts: the migrations (`Tactics.Release`), then the server |
| `config/prod.exs`, `config/runtime.exs` | Production configuration at build time, and from the environment, `BUILD_SHA` for the demos included |
| `compose.image.yaml`, `scripts/image-smoke.sh` | `just image` and `just image-smoke` |
| `compose.e2e.yaml` | `just e2e`: the same image under another name, and the browser tests |
| `.github/workflows/cd.yml` | Builds, pushes, and deploys the image |
| `.github/workflows/rollback.yml` | Puts the image of an earlier commit live |
| `scripts/deploy.sh` | Makes Coolify run the image of one commit and waits until it is live |

## Code quality

The tools are those of SuperAPI's website app (`~/Sites/code/super_api/website`), run by `just check` and not by git hooks. Every finding is fixed in the code. A suppression goes on the line, with its reason in a comment; no files are excluded and no findings are grandfathered.

- **Punctuation.** No dashes, curly quotes, or ellipsis characters in any file (`git grep`).
- **Dependencies.** `mix.lock` matches `mix.exs` and holds nothing unused. `mix hex.audit`, `mix deps.audit`, and `npm audit` look for retired packages and known vulnerabilities.
- **Format.** `mix format` with Styler. Biome formats and lints the client and `e2e/`, with the rules of SuperAPI's `biome.json`.
- **Types.** `tsc --noEmit` and `mix dialyzer`.
- **Compile.** Warnings are errors, in dev and in test.
- **Layers.** `boundary` runs in the dev compile. Each context, `Tactics.Repo`, `Tactics.Application`, and `TacticsWeb` say in `use Boundary` what they may call; only what is exported can be called from outside. Give a new context its own.
- **Cycles.** `mix xref` allows no compile-time cycle, and no runtime cycle but the one that Phoenix makes through the router.
- **Credo.** `.credo.exs` has the reasons for what is off. Our own checks are in `.credo/checks/`: no `alias ... as:`, no `with ... else`, no `_ ->` over our own tagged tuples, ASCII punctuation. The checks of `jump_credo_checks` and `oeditus_credo` run only if `.credo.exs` names them.
- **Security.** `sobelow`, set up in `.sobelow-conf`.
- **Migrations.** `mix excellent_migrations.check_safety`.

There is no coverage threshold, on purpose.

## Working constraints on this machine

These apply to everyone, subagents included.

- **Every toolchain runs in Docker.** See above.
- **Never launch a browser, or any downloaded or freshly built binary, on the host.** The Mac runs Santa with an allow-list, which kills them and shows the owner a dialog. Browser tests run inside Docker only.
- **Do not use tools that start an interpreter on the host,** such as an eval tool backed by the host's Python or Bun. Commit with plain `git`.
- **The Mac sleeps,** and long runs fail when it does. `caffeinate -ims -t 3500 &` keeps it awake for a run; end it afterwards.
- **A certificate error in an image build** (`UnknownIssuer` and the like) means TLS inspection is on. Stop and report it. Never disable certificate checks.
- **Pin dependency versions exactly** (`==` in `mix.exs`, exact versions in `package.json`, image tags with a version) and commit lockfiles.
- **The old repository, `/Users/samuel/Sites/fps_game_mvp`, is read-only reference.** Do not change it, and do not copy its code across.

## How Work Is Done Here

The owner plays a build, says what to change, and plays again.

- **A round is a branch.** Build on a branch, run `just check` and `just test-all`, merge to `main` with a fast-forward only if both pass, push when the owner is not playing, and delete the branch.
- **A slice has its own files.** The coordinator names them. Do not edit files outside your slice; if you need a change there, say so in your report.
- **Interfaces are written down first.** Where two slices meet, the coordinator fixes the interface in writing before either starts. Build to it, and report where it did not fit instead of changing it quietly.
- **Do not run whole suites while you work.** Run the tests of your own files. The coordinator runs `just check` and `just test-all` once when the slices are back.
- **Where tests stop.** Tests guard the rules, determinism, the per-team filter, and the replay of a recorded match. They do not chase coverage. The client has a few browser tests and no unit tests, while it is likely to be thrown away: one turn with every kind of input, a match of two players, and Ready on a slow connection.
- **Tests that count on live values** are loosened when a rule change asks for it, never the rule. Say which in the report.
- **A rule change updates `SPEC.md`** in the same round: the rule, the constants table, and section 14 if something was decided without asking. Something that is taken out goes into the table of section 13.1, with the reason.
- **Reports to the owner** are short and plain: what can be played and how to start it, what was and was not verified, then what to watch for when playing.
- **No polish.** Flat shapes, colours, and text labels. No sound. If you find yourself improving how something looks beyond what is needed to read the board, stop.

## Code Conventions

The reference guides are `~/Sites/code/CLAUDE.md`, `~/Sites/code/.claude/rules/elixir.md`, and `~/Sites/code/super_api/CLAUDE.md`. Read them before writing Elixir. The points below are the ones that matter most here.

### Module design

- A context is `<context>.ex` plus a `<context>/` directory. `<context>.ex` holds only the functions called from outside the context. Internal submodules are `@moduledoc false`.
- Other code calls a context through its top-level module only. Contexts reference each other as a DAG: `Tactics.Sim` depends on nothing, `Tactics.Matches` and `Tactics.Rooms` may call `Tactics.Sim`, and `Tactics.Rooms` may call `Tactics.Matches`. The web layer calls contexts, never the other way.
- Prefer deep modules. Avoid pass-through functions. Extend an existing function with an `opts` keyword list before adding a sibling.
- No compile-time xref cycles. No `alias Foo.Bar, as: Baz`.
- Do not destructure in function heads; destructure in the body. Callbacks whose clause is chosen by the message, such as `handle_call/3`, `handle_info/2`, and `handle_event/3`, are the exception.

### Results and errors

- `fetch/1` returns `{:ok, value}` or `{:error, :not_found}`. `get/1` is rarely the right choice.
- A `case` over the app's own tagged tuples is exhaustive, with no catch-all clause. Messages arriving across a process boundary are the exception: give `handle_info/2` a catch-all that logs a warning.
- Compile and test with `--warnings-as-errors`.

### Processes and state

- One GenServer per room, under a `DynamicSupervisor`, looked up through a `Registry` by room id.
- Domain supervisors are small `use Supervisor` modules, `@moduledoc false`, started from the application supervisor.

### Configuration

- Config keys are `config :tactics, Module, key: value`. Every key has a default in `config/config.exs`. Environment variables are read in `config/runtime.exs` only.
- Read config with `Application.fetch_env!`: no defaults at the call site, no `||`. Read it at the top of the call stack and pass values down.
- Swappable dependencies are behaviours, with Mox in tests. Add Mox with the first one, not before.

### Types and docs

- `@spec` and `@type` on public functions. Name primitives in specs with aliases such as `@type room_id :: String.t()`.
- `@moduledoc` and `@doc` describe the external API only. Comments explain what is not obvious from the code, and nothing else.
- Styler runs under `mix format`. Credo runs with `strict: true`.

### Client

- TypeScript, bundled by Phoenix's esbuild. Biome formats and lints it.
- One LiveView hook owns the canvas. It keeps no game state but what it was sent, and sends nothing but drafts and room actions.
