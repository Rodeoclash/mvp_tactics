defmodule TacticsWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :tactics

  @session_options [
    store: :cookie,
    key: "_tactics_key",
    signing_salt: "02WlMRmW",
    # A year, so that the name is still known after the browser was closed.
    max_age: 365 * 24 * 60 * 60,
    same_site: "Lax"
  ]

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]],
    longpoll: [connect_info: [session: @session_options]]

  plug Plug.Static,
    at: "/",
    from: :tactics,
    # The .gz files that `mix assets.deploy` writes.
    gzip: not code_reloading?,
    only: TacticsWeb.static_paths(),
    raise_on_missing_only: code_reloading?

  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :tactics
  end

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug TacticsWeb.Router
end
