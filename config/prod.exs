import Config

config :logger, level: :info

config :tactics, TacticsWeb.Endpoint,
  # Written by `mix assets.deploy`.
  cache_static_manifest: "priv/static/cache_manifest.json",
  # TLS ends at the proxy, which says in a header what the browser used. The health check
  # asks from inside the container, without TLS. Read when the endpoint compiles, so it
  # cannot move to runtime.exs.
  force_ssl: [
    rewrite_on: [:x_forwarded_proto],
    exclude: [hosts: ["localhost", "127.0.0.1"]]
  ]
