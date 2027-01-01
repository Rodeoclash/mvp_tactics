defmodule TacticsWeb do
  @moduledoc """
  The entrypoint for defining the web interface:

      use TacticsWeb, :live_view
      use TacticsWeb, :controller
      use TacticsWeb, :html
  """

  use Boundary, deps: [Tactics.Matches, Tactics.Rooms, Tactics.Sim], exports: [Endpoint]

  def static_paths, do: ~w(assets models)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      import Phoenix.Controller
      import Phoenix.LiveView.Router
      import Plug.Conn
    end
  end

  def controller do
    quote do
      use Phoenix.Controller, formats: [:html]

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView

      unquote(verified_routes())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      import Phoenix.Controller, only: [get_csrf_token: 0]

      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: TacticsWeb.Endpoint,
        router: TacticsWeb.Router,
        statics: TacticsWeb.static_paths()
    end
  end

  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
