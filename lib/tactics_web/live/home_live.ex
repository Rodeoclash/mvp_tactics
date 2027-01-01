defmodule TacticsWeb.HomeLive do
  @moduledoc false
  use TacticsWeb, :live_view

  alias Tactics.Rooms

  @impl true
  def render(assigns) do
    ~H"""
    <main>
      <h1>Isometric tactics</h1>
      <p>Create a room and share its link. Play alone against hostiles, or with others.</p>
      <button id="create-room" phx-click="create">Create room</button>
      <p><.link href={~p"/demos"}>Recorded matches</.link></p>
    </main>
    """
  end

  @impl true
  def handle_event("create", _params, socket) do
    {:ok, room_id} = Rooms.create()
    {:noreply, push_navigate(socket, to: ~p"/r/#{room_id}")}
  end
end
