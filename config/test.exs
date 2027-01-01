import Config

config :logger, level: :warning

config :phoenix, :plug_init_mode, :runtime
config :phoenix, sort_verified_routes_query_params: true

config :phoenix_live_view, enable_expensive_runtime_checks: true

config :tactics, Tactics.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "postgres",
  database: "tactics_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :tactics, TacticsWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "6kJQIjZK2xEPYmd7wU/Vdi4FTaOvqDWD9o8NudcpzljImEUpADL8jsx69mXeVp2E",
  server: false
