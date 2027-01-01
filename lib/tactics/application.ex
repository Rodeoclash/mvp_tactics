defmodule Tactics.Application do
  @moduledoc false

  use Application
  use Boundary, deps: [Tactics.Repo, Tactics.Rooms, TacticsWeb]

  @impl true
  def start(_type, _args) do
    children = [
      Tactics.Repo,
      {Phoenix.PubSub, name: Tactics.PubSub},
      Tactics.Rooms.Supervisor,
      TacticsWeb.Endpoint
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Tactics.Supervisor)
  end

  @impl true
  def config_change(changed, _new, removed) do
    TacticsWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
