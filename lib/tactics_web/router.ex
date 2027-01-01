defmodule TacticsWeb.Router do
  use TacticsWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {TacticsWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug TacticsWeb.Plugs.Player
  end

  scope "/", TacticsWeb do
    pipe_through :browser

    live "/", HomeLive
    live "/r/:id", RoomLive
    post "/r/:id/name", NameController, :create
  end
end
