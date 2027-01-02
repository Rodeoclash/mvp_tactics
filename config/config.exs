import Config

config :esbuild,
  version: "0.28.2",
  tactics: [
    args: ~w(js/app.ts css/app.css --bundle --target=es2022 --outdir=../priv/static/assets),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

config :phoenix, :json_library, Jason

# The git commit that is running, stored with each recorded match. The image sets it, see
# runtime.exs.
config :tactics, Tactics.Matches, build: "dev"

# Constants of rooms and the client, see SPEC.md section 9. None of them reach the rules.
config :tactics, Tactics.Rooms,
  # Upper bound on the planning phase. 0 means no limit
  planning_seconds: 30,
  # Wall-clock time to show one step
  playback_step_ms: 500,
  # Players in a squad
  team_size: 4,
  # Hostiles in a room
  max_hostiles: 8,
  # Turns after which a match is a draw
  max_turns: 40,
  # How long a room stays open with nobody connected
  empty_room_ttl_seconds: 300,
  # The maps that a lobby can pick, as files in `priv/maps/`. The first is picked to start with
  maps: ["yard01", "office01"]

# Constants of the rules, see SPEC.md section 9. Read at the start of a match, passed to
# the rules, and stored with each recorded match.
config :tactics, Tactics.Sim,
  # The squads that there are, in the order in which they are shown. Every map has start tiles
  # for each, under its name. A record does not have them
  squads: [:a, :b, :c, :d],
  constants: [
    # Steps in a turn
    steps_per_turn: 8,
    # Tiles that a move covers at most
    move_max: 6,
    # Health of a character
    health: 100,
    # What there is to carry. `range` is in tiles, at least 2. `arm` is how many steps a cone
    # takes to come up, and `cycle` how many steps lie between two shots. The chance to hit is
    # `near_pct` up to `near_range` tiles and falls evenly to `far_pct` at the full range.
    # `loud` is how many tiles away a shot is heard. The keys are strings, so that a recorded
    # match has them as they are here.
    guns: [
      %{
        "id" => "shotgun",
        "name" => "Shotgun",
        "cone" => "wide",
        "range" => 6,
        "arm" => 1,
        "cycle" => 2,
        "damage" => 60,
        "near_pct" => 95,
        "near_range" => 3,
        "far_pct" => 50,
        "loud" => 16
      },
      %{
        "id" => "smg",
        "name" => "SMG",
        "cone" => "medium",
        "range" => 10,
        "arm" => 1,
        "cycle" => 1,
        "damage" => 25,
        "near_pct" => 80,
        "near_range" => 4,
        "far_pct" => 35,
        "loud" => 12
      },
      %{
        "id" => "rifle",
        "name" => "Rifle",
        "cone" => "narrow",
        "range" => 16,
        "arm" => 2,
        "cycle" => 2,
        "damage" => 50,
        "near_pct" => 90,
        "near_range" => 6,
        "far_pct" => 55,
        "loud" => 20
      }
    ],
    # What a player carries who did not pick
    default_gun: "smg",
    # What a bot on a squad carries
    bot_gun: "smg",
    # What each kind of hostile carries
    patrol_gun: "smg",
    hunter_gun: "shotgun",
    # Tiles that a character sees
    sight_range: 18,
    # Width of the arc that a character sees, around the direction it faces: 90, 180, 270,
    # or 360, which sees all round
    sight_arc_deg: 180,
    # Taken off for a target in cover
    cover_penalty_pct: 30,
    # Taken off for a target that moved in the step
    moving_penalty_pct: 20,
    # Lower bound of the chance to hit
    hit_min_pct: 5,
    # Upper bound of the chance to hit
    hit_max_pct: 95,
    # Turns without seeing or hearing anybody after which a hostile goes back to what it did
    hostile_forget_turns: 2,
    # Tiles that a patrol walks in a turn at most
    patrol_move: 5,
    # How many steps further a hunter goes to stay out of view for one. Without a limit it
    # walks round the whole map to save a few
    hunter_detour_steps: 3,
    # The same for a bot on its way to an enemy that its squad knows of
    bot_detour_steps: 3,
    # Steps of walking within which a bot lets such an enemy come instead of going to it
    bot_hold_range: 8,
    # Health at or below which a bot backs off out of sight, and goes to nobody. 0 never does
    bot_retreat_health: 50
  ]

config :tactics, TacticsWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [formats: [html: TacticsWeb.ErrorHTML], layout: false],
  pubsub_server: Tactics.PubSub,
  live_view: [signing_salt: "B6quicqA"]

config :tactics,
  ecto_repos: [Tactics.Repo],
  generators: [timestamp_type: :utc_datetime]

# Must stay last, so that it overrides the configuration above.
import_config "#{config_env()}.exs"
