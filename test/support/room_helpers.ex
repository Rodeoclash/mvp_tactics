defmodule Tactics.RoomHelpers do
  @moduledoc false
  # Players of a room, each with a connection of its own. What the room sends to one arrives
  # at the test as `{token, event, payload}`.

  import ExUnit.Callbacks

  alias Tactics.Rooms
  alias Tactics.Rooms.Match

  defmodule Connection do
    @moduledoc false
    use GenServer, restart: :temporary

    def start_link(token_and_test), do: GenServer.start_link(__MODULE__, token_and_test)

    @impl true
    def init(token_and_test), do: {:ok, token_and_test}

    @impl true
    def handle_info({:room, event, payload}, {token, test} = state) do
      send(test, {token, event, payload})
      {:noreply, state}
    end
  end

  @doc """
  A room without waits: no limit on planning, and playback takes no time. It closes with the
  test, and so cannot write a match into the database of the next one.
  """
  def room(opts \\ []) do
    {:ok, room_id} = [planning_seconds: 0, playback_step_ms: 0] |> Keyword.merge(opts) |> Rooms.create()
    pid = room_pid(room_id)
    on_exit(fn -> DynamicSupervisor.terminate_child(Tactics.Rooms.RoomSupervisor, pid) end)
    room_id
  end

  @doc "Does something for a player, and waits for what comes of it, see `settle/1`."
  def act(room_id, token, action) do
    reply = Rooms.act(room_id, token, action)
    settle(room_id)
    reply
  end

  @doc """
  Waits until the room has done all that it can without a player, playback that takes no time
  included, and the connections have handled what it sent. What the test is going to get is
  there then, so no test depends on how fast the machine is.
  """
  def settle(room_id) do
    %{match: match, settings: settings, players: players} = :sys.get_state(room_pid(room_id), :infinity)

    if match != nil and Match.phase(match) == :action and settings.playback_step_ms == 0 do
      settle(room_id)
    else
      for {_, %{pid: pid}} <- players, pid not in [nil, self()], do: :sys.get_state(pid, :infinity)
      :ok
    end
  end

  @doc "Connects a player. Returns the connection and the snapshot."
  def connect(room_id, token) do
    pid = connection(token)
    {:ok, snapshot} = Rooms.join(room_id, token, String.capitalize(token), pid)
    {pid, snapshot}
  end

  def connection(token), do: start_supervised!({Connection, {token, self()}}, id: make_ref())

  @doc "Cuts a connection, and waits until the room knows."
  def disconnect(room_id, pid) do
    monitor = Process.monitor(pid)
    Process.exit(pid, :kill)

    receive do
      {:DOWN, ^monitor, _, _, _} -> :ok
    end

    # The room got its own :DOWN no later than this call.
    settle(room_id)
  end

  def room_pid(room_id) do
    [{pid, _}] = Registry.lookup(Rooms.Registry, room_id)
    pid
  end

  @doc """
  Starts a match of `{token, side}` against hostiles, with a bot for each side in `bots`. Returns
  the connections by token.
  """
  def start_match(room_id, players, kinds, bots \\ []) do
    connections = Map.new(players, fn {token, _} -> {token, room_id |> connect(token) |> elem(0)} end)
    [{first, _} | _] = players

    for {token, side} <- players, do: :ok = act(room_id, token, {:side, side})
    for kind <- kinds, do: :ok = act(room_id, first, {:add_hostile, kind})
    for side <- bots, do: :ok = act(room_id, first, {:add_bot, side})
    for {token, _} <- players, do: :ok = act(room_id, token, {:ready, true})

    connections
  end
end
