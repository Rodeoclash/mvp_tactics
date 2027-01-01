defmodule Tactics.Rooms.Supervisor do
  @moduledoc false
  use Supervisor

  def start_link(_opts), do: Supervisor.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(_) do
    children = [
      {Registry, keys: :unique, name: Tactics.Rooms.Registry},
      {DynamicSupervisor, name: Tactics.Rooms.RoomSupervisor}
    ]

    # Rooms are found through the registry only, so they go when it does.
    Supervisor.init(children, strategy: :one_for_all)
  end
end
