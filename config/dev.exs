import Config

config :logger, :default_formatter, format: "[$level] $message\n"

config :phoenix, :plug_init_mode, :runtime
config :phoenix, :stacktrace_depth, 20

config :phoenix_live_view,
  # Changing the next two needs `mix clean` and a full recompile.
  debug_heex_annotations: true,
  debug_attributes: true,
  enable_expensive_runtime_checks: true

config :tactics, Tactics.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "postgres",
  database: "tactics_dev",
  stacktrace: true,
  show_sensitive_data_on_connection_error: true

config :tactics, TacticsWeb.Endpoint,
  # All interfaces, so that the port published by the container is reachable from the host.
  http: [ip: {0, 0, 0, 0}, port: 4000],
  # The port that compose.yaml publishes on the host, for the address printed at the start.
  url: [port: 4010],
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  secret_key_base: "HaFw8Zt/nWAa5kqY6r1RhzZhTnF7BF2qab9TslVNLQAFH5XsHY+gA129NuqcFt+F",
  watchers: [
    esbuild: {Esbuild, :install_and_run, [:tactics, ~w(--sourcemap=inline --watch)]}
  ]
