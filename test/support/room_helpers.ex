defmodule Tactics.RoomHelpers do
  @moduledoc false
  # Players of a room, each with a connection of its own. What the room sends to one arrives
  # at the test as `{token, event, payload}`.

  import ExUnit.Assertions
  import ExUnit.Callbacks

  alias Tactics.Rooms

  @doc "A room without waits: no limit on planning, and playback takes no time."
  def room(opts \\ []) do
    {:ok, room_id} = [planning_seconds: 0, playback_step_ms: 0] |> Keyword.merge(opts) |> Rooms.create()
    room_id
  end

  @doc "Connects a player. Returns the connection and the snapshot."
  def connect(room_id, token) do
    pid = connection(token)
    {:ok, snapshot} = Rooms.join(room_id, token, String.capitalize(token), pid)
    {pid, snapshot}
  end

  def connection(token) do
    test = self()
    start_supervised!({Task, fn -> forward(token, test) end}, id: make_ref())
  end

  defp forward(token, test) do
    receive do
      {:room, event, payload} -> send(test, {token, event, payload})
    end

    forward(token, test)
  end

  @doc "Cuts a connection, and waits until the room knows."
  def disconnect(room_id, pid) do
    monitor = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^monitor, _, _, _}
    # The room got its own :DOWN no later than this call.
    :sys.get_state(room_pid(room_id))
  end

  def room_pid(room_id) do
    [{pid, _}] = Registry.lookup(Rooms.Registry, room_id)
    pid
  end

  @doc "Starts a match of `{token, side}` against hostiles. Returns the connections by token."
  def start_match(room_id, players, kinds) do
    connections = Map.new(players, fn {token, _} -> {token, room_id |> connect(token) |> elem(0)} end)
    [{first, _} | _] = players

    for {token, side} <- players, do: :ok = Rooms.act(room_id, token, {:side, side})
    for kind <- kinds, do: :ok = Rooms.act(room_id, first, {:add_hostile, kind})
    for {token, _} <- players, do: :ok = Rooms.act(room_id, token, {:ready, true})

    connections
  end
end
