defmodule Tactics.Rooms do
  @moduledoc """
  Rooms in which people meet, set up a match, and play it.

  A player is known by a token, a random string that the browser keeps. One token is one
  player in a room: a later connection with the same token takes over from the one before.

  ## Messages

  The room sends `{:room, event, payload}` to the pid of each player's connection:

    * `:lobby`, whenever the lobby changes, and after a match
    * `:planning`, as each planning phase begins
    * `:team_draft`, when a teammate's draft changed, and for each bot of the squad whose plan changed by a
      draft of any of its players
    * `:ready`, when somebody of the squad locked a plan in, or took that back
    * `:action`, as each action phase begins
    * `:ended`, after the last action phase. A `:lobby` follows
    * `:replaced`, when another connection took over. Nothing follows

  `docs/wire.md` has the payloads. A payload holds only what the squad of its player may know.

  `join/4` returns what the new connection has missed, as a list of `{event, payload}` in
  order, and does not send those as messages. It is one `:lobby`, or one `:planning`, or in an
  action phase the `:planning` that the turn began with and then the `:action`.
  """

  # The supervisor is there for `Tactics.Application` alone.
  use Boundary, deps: [Tactics.Matches, Tactics.Sim], exports: [Supervisor]

  alias Tactics.Rooms.Room
  alias Tactics.Sim

  @type room_id :: String.t()
  @type token :: String.t()
  @type player_id :: pos_integer
  @type event :: :lobby | :planning | :team_draft | :ready | :action | :ended | :replaced
  @type snapshot :: [{event, payload :: map}]

  @type action ::
          {:side, Sim.squad()}
          | {:gun, Sim.gun_id()}
          | {:map, map_id :: String.t()}
          | {:name, String.t()}
          | {:ready, boolean}
          | {:add_bot, Sim.squad()}
          | {:remove_bot, bot_id :: pos_integer}
          | {:add_hostile, :patrol | :hunter}
          | {:remove_hostile, hostile_id :: pos_integer}
          | {:draft, Sim.draft()}
          | {:probe, Sim.draft()}
          | :leave

  @doc """
  Opens a room. It closes when nobody has been connected for a while.

  The options stand in for the values under `config :tactics, Tactics.Rooms`.
  """
  @spec create([option]) :: {:ok, room_id}
        when option:
               {:planning_seconds, non_neg_integer}
               | {:playback_step_ms, non_neg_integer}
               | {:team_size, pos_integer}
               | {:max_hostiles, non_neg_integer}
               | {:max_turns, pos_integer}
               | {:empty_room_ttl_seconds, non_neg_integer}
               | {:maps, [String.t(), ...]}
  def create(opts \\ []) do
    rules = Application.fetch_env!(:tactics, Sim)
    constants = Keyword.fetch!(rules, :constants)
    settings = :tactics |> Application.fetch_env!(__MODULE__) |> Keyword.merge(opts) |> Map.new()
    settings = Map.put(settings, :squads, Keyword.fetch!(rules, :squads))
    room_id = Base.encode32(:crypto.strong_rand_bytes(5), case: :lower)
    {:ok, _} = DynamicSupervisor.start_child(Tactics.Rooms.RoomSupervisor, {Room, {room_id, settings, constants}})
    {:ok, room_id}
  end

  @doc """
  Makes `pid` the connection of a player, who is new to the room or comes back. The name is
  trimmed and cut, here and in the action that changes it, and a blank one leaves the name as it was.

  While a match runs, only its players get in.
  """
  @spec join(room_id, token, name :: String.t(), pid) ::
          {:ok, snapshot} | {:error, :not_found | :full | :match_running}
  def join(room_id, token, name, pid) when is_binary(room_id) and is_binary(token) and is_binary(name) and is_pid(pid) do
    call(room_id, {:join, token, name, pid})
  end

  @doc """
  Does something for a player. A draft or a probe is answered with its preview.

  Anything at the wrong time is `{:error, :not_now}`. So is getting ready in the lobby without
  a side. The error is `:not_found` if the room is gone or the token is not in it.
  """
  @spec act(room_id, token, action) ::
          :ok
          | {:ok, Sim.preview()}
          | {:error, :not_now | :full | :no_such_gun | :no_such_map | :not_found | Sim.plan_error()}
  def act(room_id, token, action) when is_binary(room_id) and is_binary(token) do
    call(room_id, {:act, token, action})
  end

  defp call(room_id, message) do
    GenServer.call(Room.via(room_id), message)
  catch
    # It was never there, or closed meanwhile.
    :exit, {reason, {GenServer, :call, _}} when reason in [:noproc, :normal] -> {:error, :not_found}
  end
end
