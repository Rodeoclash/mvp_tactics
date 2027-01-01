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
