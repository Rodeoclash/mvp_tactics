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
  # The map that rooms play
  map: "yard01"

# Constants of the rules, see SPEC.md section 9. Read at the start of a match, passed to
# the rules, and stored with each recorded match.
config :tactics, Tactics.Sim,
  constants: [
    # Steps in a turn
    steps_per_turn: 8,
    # Points a character gets each turn
    points_per_turn: 8,
    # Most unspent points that carry over to the next turn
    bank_max: 4,
    # Health of a character
    health: 100,
    # Damage of a hit
    shot_damage: 40,
    # Tiles that a cone and a shot reach
    weapon_range: 14,
    # Tiles that a character sees
    sight_range: 18,
    # Width of the arc that a character sees, around the direction it faces: 90, 180, 270,
    # or 360, which sees all round
    sight_arc_deg: 180,
    # Points that turning on the spot costs
    face_points: 1,
    # Chance to hit up to hit_near_range tiles
    hit_near_pct: 90,
    # Tiles up to which hit_near_pct holds
    hit_near_range: 4,
    # Chance to hit at weapon_range
    hit_far_pct: 40,
    # Taken off for a target in cover
    cover_penalty_pct: 30,
    # Taken off for a target that moved in the step
    moving_penalty_pct: 20,
    # Taken off for a target that sprinted in the step
    sprint_penalty_pct: 35,
    # Lower bound of the chance to hit
    hit_min_pct: 5,
    # Upper bound of the chance to hit
    hit_max_pct: 95,
    # Steps and points to set up a narrow cone
    cone_narrow_setup: 1,
    # Steps and points to set up a medium cone
    cone_medium_setup: 2,
    # Steps and points to set up a wide cone
    cone_wide_setup: 3,
    # Points to hold a narrow cone for a turn
    cone_narrow_upkeep: 5,
    # Points to hold a medium cone for a turn
    cone_medium_upkeep: 6,
    # Points to hold a wide cone for a turn
    cone_wide_upkeep: 7,
    # Turns without seeing anybody after which a hostile goes back to what it did
    hostile_forget_turns: 2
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
