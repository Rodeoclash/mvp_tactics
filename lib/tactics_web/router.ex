defmodule TacticsWeb.Router do
  use TacticsWeb, :router

  # Scripts, styles, and the socket come from this server. The empty icon of the root layout
  # is a data URL.
  @security_headers %{
    "content-security-policy" => "default-src 'self'; img-src 'self' data:; base-uri 'self'; frame-ancestors 'self'"
  }

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {TacticsWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @security_headers
    plug TacticsWeb.Plugs.Player
  end

  # For files, which are the same for everybody and are asked for by more than browsers.
  pipeline :download do
    plug :put_secure_browser_headers, @security_headers
  end

  scope "/", TacticsWeb do
    pipe_through :browser

    get "/demos", DemoController, :index
    live "/", HomeLive
    live "/r/:id", RoomLive
    post "/r/:id/name", NameController, :create
  end

  scope "/demos", TacticsWeb do
    pipe_through :download

    get "/:id", DemoController, :show
  end

  scope "/health", TacticsWeb do
    get "/live", HealthController, :live
  end
end
