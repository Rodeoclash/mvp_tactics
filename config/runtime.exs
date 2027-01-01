import Config

if config_env() == :dev do
  # Here and not in dev.exs, because compiled regexes cannot be stored in compile-time config.
  config :tactics, TacticsWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        ~r"priv/static/.*\.(js|css)$"E,
        ~r"lib/tactics_web/router\.ex$"E,
        ~r"lib/tactics_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]

  # The browser tests have a database of their own, see compose.yaml.
  if database = System.get_env("DATABASE_NAME") do
    config :tactics, Tactics.Repo, database: database
  end
end

# The full git commit, set by the Dockerfile.
if build = System.get_env("BUILD_SHA") do
  config :tactics, Tactics.Matches, build: build
end

# Set by rel/overlays/bin/server, so that the other commands of a release start no server.
if System.get_env("PHX_SERVER") do
  config :tactics, TacticsWeb.Endpoint, server: true
end

if config_env() == :prod do
  config :tactics, Tactics.Repo,
    url: System.fetch_env!("DATABASE_URL"),
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "10")),
    socket_options: if(System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: [])

  config :tactics, TacticsWeb.Endpoint,
    # The public address. The origin check of the sockets lets only this host in.
    url: [host: System.fetch_env!("PHX_HOST"), port: 443, scheme: "https"],
    # All interfaces, IPv4 too.
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: String.to_integer(System.get_env("PORT", "4000"))],
    secret_key_base: System.fetch_env!("SECRET_KEY_BASE")
end
