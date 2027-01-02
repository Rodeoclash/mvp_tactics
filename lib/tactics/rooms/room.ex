defmodule Tactics.Rooms.Room do
  @moduledoc false
  # Owns the players and their connections, the lobby, and the clock. The turn itself is in
  # `Tactics.Rooms.Match`.

  use GenServer, restart: :temporary

  alias Tactics.Matches
  alias Tactics.Rooms.Match
  alias Tactics.Sim

  require Logger

  # Long enough to reload the page without losing the place.
  @lobby_grace_ms 10_000

  @name_length 20

  @kinds [:patrol, :hunter]

  def via(room_id), do: {:via, Registry, {Tactics.Rooms.Registry, room_id}}

  def start_link({room_id, settings, constants}) do
    GenServer.start_link(__MODULE__, {room_id, settings, constants}, name: via(room_id))
  end

  @impl true
  def init({room_id, settings, constants}) do
    state = %{
      id: room_id,
      settings: settings,
      # Of the rules
      constants: constants,
      # `%{id, name}` of each that can be picked, and the id of the one that is
      maps: for(id <- settings.maps, do: %{id: id, name: id |> Matches.load_map!() |> Sim.map_name()}),
      map: hd(settings.maps),
      # By token
      players: %{},
      # `%{id, side}`
      bots: [],
      # `%{id, kind}`
      hostiles: [],
      # Players, bots, and hostiles share the numbers in the lobby. A match numbers them anew.
      next_id: 1,
      last_outcome: nil,
      match: nil,
      # Each timer carries a ref, and counts only while that ref is the one kept here.
      phase_timer: nil,
      deadline: nil,
      close_timer: nil
    }

    {:ok, watch_empty(state)}
  end

  @impl true
  def handle_call({:join, token, name, pid}, _from, state) do
    case state do
      %{players: %{^token => player}} ->
        player |> rename(name) |> connect(pid, state)

      %{match: %Match{}} ->
        {:reply, {:error, :match_running}, state}

      %{players: players, settings: %{squads: squads, team_size: team_size}}
      when map_size(players) >= length(squads) * team_size ->
        {:reply, {:error, :full}, state}

      %{next_id: id} ->
        player = %{
          id: id,
          token: token,
          name: nil,
          side: nil,
          gun: Sim.default_gun(state.constants, :player),
          ready: false,
          pid: nil,
          monitor: nil,
          # Set while away from the lobby
          drop_timer: nil,
          char_id: nil
        }

        player |> rename(name) |> connect(pid, %{state | next_id: id + 1})
    end
  end

  def handle_call({:act, token, action}, _from, state) do
    case state.players do
      %{^token => player} ->
        {reply, state} = act(action, player, state)
        {:reply, reply, state}

      _ ->
        {:reply, {:error, :not_found}, state}
    end
  end

  @impl true
  def handle_info({:phase_over, ref}, %{phase_timer: ref} = state) do
    case Match.phase(state.match) do
      :planning -> {:noreply, resolve(state)}
      :action -> {:noreply, advance(state)}
    end
  end

  def handle_info({:phase_over, _}, state), do: {:noreply, state}

  def handle_info({:close, ref}, %{close_timer: ref} = state), do: {:stop, :normal, state}
  def handle_info({:close, _}, state), do: {:noreply, state}

  def handle_info({:drop, ref}, state) do
    case Enum.find(Map.values(state.players), &(&1.drop_timer == ref)) do
      nil -> {:noreply, state}
      player -> {:noreply, remove(player, state)}
    end
  end

  def handle_info({:DOWN, monitor, :process, _, _} = message, state) do
    case Enum.find(Map.values(state.players), &(&1.monitor == monitor)) do
      nil -> unexpected(message, state)
      player -> {:noreply, disconnect(player, state)}
    end
  end

  def handle_info(message, state), do: unexpected(message, state)

  defp unexpected(message, state) do
    Logger.warning("Room #{state.id} got an unexpected message: #{inspect(message)}")
    {:noreply, state}
  end

  ## Connections

  defp connect(player, pid, state) do
    if player.monitor, do: Process.demonitor(player.monitor, [:flush])
    if player.pid not in [nil, pid], do: send_to(player, :replaced, %{})

    player = %{player | pid: pid, monitor: Process.monitor(pid), drop_timer: nil}
    state = player |> put_player(state) |> watch_empty()
    if state.match == nil, do: announce_lobby(state, player.token)
    {:reply, {:ok, snapshot(player, state)}, state}
  end

  defp snapshot(player, %{match: nil} = state), do: [{:lobby, lobby_payload(player, state)}]

  defp snapshot(player, state) do
    %{match: match, settings: settings} = state
    planning = {:planning, planning_payload(player, state)}

    case Match.phase(match) do
      :planning -> [planning]
      :action -> [planning, {:action, Match.action_payload(match, player.side, settings.playback_step_ms)}]
    end
  end

  # A player of a match keeps the place to the end. In the lobby it is kept for a moment.
  defp disconnect(player, state) do
    if player.monitor, do: Process.demonitor(player.monitor, [:flush])
    player = %{player | pid: nil, monitor: nil}

    if state.match do
      player |> put_player(state) |> watch_empty() |> resolve_if_ready()
    else
      state = player |> start_drop_timer() |> put_player(state) |> watch_empty()
      announce_lobby(state)
      state
    end
  end

  defp start_drop_timer(player), do: %{player | drop_timer: start_timer(:drop, @lobby_grace_ms)}

  defp remove(player, state) do
    if player.monitor, do: Process.demonitor(player.monitor, [:flush])
    %{state | players: Map.delete(state.players, player.token)} |> watch_empty() |> start_or_announce()
  end

  defp watch_empty(state) do
    cond do
      Enum.any?(players(state), & &1.pid) -> %{state | close_timer: nil}
      state.close_timer -> state
      true -> %{state | close_timer: start_timer(:close, state.settings.empty_room_ttl_seconds * 1000)}
    end
  end

  defp start_timer(name, ms) do
    ref = make_ref()
    Process.send_after(self(), {name, ref}, ms)
    ref
  end

  # A blank name leaves the one before it.
  defp rename(player, name) do
    case name |> String.trim() |> String.slice(0, @name_length) do
      "" -> %{player | name: player.name || "Player #{player.id}"}
      name -> %{player | name: name}
    end
  end

  defp players(state), do: state.players |> Map.values() |> Enum.sort_by(& &1.id)
  defp put_player(player, state), do: put_in(state.players[player.token], player)

  defp send_to(%{pid: nil}, _event, _payload), do: :ok
  defp send_to(%{pid: pid}, event, payload), do: send(pid, {:room, event, payload})

  ## Actions in the lobby

  defp act(:leave, player, %{match: nil} = state), do: {:ok, remove(player, state)}
  defp act(:leave, player, state), do: {:ok, disconnect(player, state)}

  defp act({:side, side}, player, %{match: nil} = state) do
    cond do
      side not in state.settings.squads -> {{:error, :not_now}, state}
      player.side == side -> {:ok, state}
      full?(side, state) -> {{:error, :full}, state}
      true -> {:ok, %{player | side: side} |> put_player(state) |> change_setup()}
    end
  end

  # Nobody else has to think again for that, so Ready stays.
  defp act({:gun, gun}, player, %{match: nil} = state) do
    if Enum.any?(Sim.guns(state.constants), &(&1.id == gun)) do
      state = put_player(%{player | gun: gun}, state)
      announce_lobby(state)
      {:ok, state}
    else
      {{:error, :no_such_gun}, state}
    end
  end

  defp act({:map, map}, _player, %{match: nil} = state) do
    cond do
      map == state.map -> {:ok, state}
      Enum.any?(state.maps, &(&1.id == map)) -> {:ok, change_setup(%{state | map: map})}
      true -> {{:error, :no_such_map}, state}
    end
  end

  defp act({:name, name}, player, %{match: nil} = state) when is_binary(name) do
    state = player |> rename(name) |> put_player(state)
    announce_lobby(state)
    {:ok, state}
  end

  defp act({:add_bot, side}, _player, %{match: nil} = state) do
    %{bots: bots, next_id: id, settings: %{squads: squads}} = state

    cond do
      side not in squads -> {{:error, :not_now}, state}
      full?(side, state) -> {{:error, :full}, state}
      true -> {:ok, change_setup(%{state | bots: bots ++ [%{id: id, side: side}], next_id: id + 1})}
    end
  end

  defp act({:remove_bot, id}, _player, %{match: nil} = state) do
    case Enum.reject(state.bots, &(&1.id == id)) do
      bots when bots == state.bots -> {:ok, state}
      bots -> {:ok, change_setup(%{state | bots: bots})}
    end
  end

  defp act({:add_hostile, kind}, _player, %{match: nil} = state) when kind in @kinds do
    %{hostiles: hostiles, next_id: id, settings: settings} = state

    if length(hostiles) >= settings.max_hostiles,
      do: {{:error, :full}, state},
      else: {:ok, change_setup(%{state | hostiles: hostiles ++ [%{id: id, kind: kind}], next_id: id + 1})}
  end

  defp act({:remove_hostile, id}, _player, %{match: nil} = state) do
    case Enum.reject(state.hostiles, &(&1.id == id)) do
      hostiles when hostiles == state.hostiles -> {:ok, state}
      hostiles -> {:ok, change_setup(%{state | hostiles: hostiles})}
    end
  end

  defp act({:ready, ready}, %{side: side} = player, %{match: nil} = state)
       when is_boolean(ready) and (side != nil or not ready) do
    {:ok, %{player | ready: ready} |> put_player(state) |> start_or_announce()}
  end

  ## Actions in a match

  defp act({:ready, ready}, player, %{match: %Match{}} = state) when is_boolean(ready) do
    if can_plan?(player, state) do
      state = %{state | match: Match.put_ready(state.match, player.char_id, ready)}
      send_to_squad(state, player.side, :ready, %{ready: Match.ready(state.match, player.side)})
      {:ok, resolve_if_ready(state)}
    else
      {{:error, :not_now}, state}
    end
  end

  defp act({:draft, draft}, player, %{match: %Match{} = match} = state) do
    %{char_id: char_id, side: side, token: token} = player

    if can_plan?(player, state) and not Match.ready?(match, char_id) do
      case Match.draft(match, char_id, side, draft) do
        {:ok, preview, bots, match} ->
          send_to_squad(state, side, :team_draft, %{id: char_id, preview: preview}, token)
          Enum.each(bots, &send_to_squad(state, side, :team_draft, &1))
          {{:ok, preview}, %{state | match: match}}

        {:error, reason} ->
          {{:error, reason}, state}
      end
    else
      {{:error, :not_now}, state}
    end
  end

  defp act({:probe, draft}, player, %{match: %Match{} = match} = state) do
    if can_plan?(player, state),
      do: {Match.probe(match, player.char_id, draft), state},
      else: {{:error, :not_now}, state}
  end

  defp act(_action, _player, state), do: {{:error, :not_now}, state}

  defp can_plan?(player, %{match: match}) do
    Match.phase(match) == :planning and player.char_id in Match.living(match)
  end

  ## The lobby

  defp full?(side, state) do
    Enum.count(players(state) ++ state.bots, &(&1.side == side)) >= state.settings.team_size
  end

  # Ready is about the match as it was set up then.
  defp change_setup(state) do
    state = unready_all(state)
    announce_lobby(state)
    state
  end

  defp unready_all(state) do
    %{state | players: Map.new(state.players, fn {token, player} -> {token, %{player | ready: false}} end)}
  end

  defp start_or_announce(state) do
    if can_start?(state) and Enum.all?(players(state), & &1.ready) do
      start_match(state)
    else
      announce_lobby(state)
      state
    end
  end

  # Whether Ready from everybody is all that is missing. Bots alone play no match.
  defp can_start?(state) do
    players = Enum.map(players(state), & &1.side)
    bots = Enum.map(state.bots, & &1.side)
    hostile = if state.hostiles == [], do: [], else: [:hostile]
    players != [] and nil not in players and length(Enum.uniq(players ++ bots ++ hostile)) >= 2
  end

  defp announce_lobby(state, except \\ nil) do
    for player <- players(state), player.token != except, do: send_to(player, :lobby, lobby_payload(player, state))
  end

  defp lobby_payload(player, state) do
    %{
      room_id: state.id,
      you: player.id,
      players:
        for(
          %{id: id, name: name, side: side, gun: gun, ready: ready, pid: pid} <- players(state),
          do: %{id: id, name: name, side: side, gun: gun, ready: ready, connected: pid != nil}
        ),
      bots: Enum.map(state.bots, &Map.put(&1, :gun, Sim.default_gun(state.constants, :bot))),
      hostiles: Enum.map(state.hostiles, &Map.put(&1, :gun, Sim.default_gun(state.constants, &1.kind))),
      guns: Sim.guns(state.constants),
      squads: state.settings.squads,
      map: state.map,
      maps: state.maps,
      can_start: can_start?(state),
      last_outcome: state.last_outcome
    }
  end

  ## The match

  defp start_match(state) do
    %{settings: settings, constants: constants, bots: bots, hostiles: hostiles} = state

    # The players of a squad come before its bots.
    seats = (players(state) ++ bots) |> Enum.sort_by(& &1.side) |> Enum.with_index(1)

    people =
      Enum.map(seats, fn
        {%{token: _, side: side, name: name, gun: gun}, id} ->
          %{id: id, side: side, kind: :player, name: name, gun: gun}

        {%{side: side}, id} ->
          %{id: id, side: side, kind: :bot, name: "Bot #{id}", gun: Sim.default_gun(constants, :bot)}
      end)

    players = for {%{token: token} = player, id} <- seats, into: %{}, do: {token, %{player | char_id: id}}

    match =
      Match.start(people, Enum.map(hostiles, & &1.kind),
        constants: constants,
        map: state.map,
        max_turns: settings.max_turns,
        seed: :rand.uniform(0x100000000)
      )

    begin_planning(%{state | players: players, match: match})
  end

  defp begin_planning(state) do
    state =
      case state.settings.planning_seconds do
        0 -> %{state | phase_timer: nil, deadline: nil}
        seconds -> %{state | phase_timer: start_timer(:phase_over, seconds * 1000), deadline: now() + seconds * 1000}
      end

    for player <- players(state), do: send_to(player, :planning, planning_payload(player, state))

    # With only bots left to fight, there is nobody to plan, and the match plays on by itself.
    if Match.living(state.match) == [], do: resolve(state), else: state
  end

  defp planning_payload(player, state) do
    %{match: match, settings: settings} = state
    Match.planning_payload(match, player.char_id, player.side, seconds_left(state), settings.playback_step_ms)
  end

  defp seconds_left(%{deadline: nil}), do: nil
  defp seconds_left(%{deadline: deadline}), do: max(0, div(deadline - now() + 999, 1000))

  defp now, do: System.monotonic_time(:millisecond)

  # With nobody there to be ready, the clock runs down. Otherwise reloading the page alone
  # would throw the turn away.
  defp resolve_if_ready(%{match: match} = state) do
    waiting_for = Enum.filter(Match.living(match), &(&1 in connected(state)))

    if Match.phase(match) == :planning and waiting_for != [] and Enum.all?(waiting_for, &Match.ready?(match, &1)),
      do: resolve(state),
      else: state
  end

  defp connected(state), do: for(%{pid: pid, char_id: char_id} <- players(state), pid != nil, do: char_id)

  defp resolve(state) do
    %{match: match, settings: %{playback_step_ms: step_ms}} = state
    match = Match.resolve(match, connected(state))

    for player <- players(state), do: send_to(player, :action, Match.action_payload(match, player.side, step_ms))

    # The pause after the last step is as long as a step.
    timer = start_timer(:phase_over, (length(match.result.trace) + 1) * step_ms)
    %{state | match: match, phase_timer: timer, deadline: nil}
  end

  defp advance(%{match: match} = state) do
    case Match.advance(match) do
      {:running, match} -> begin_planning(%{state | match: match})
      {:ended, outcome} -> end_match(state, outcome)
    end
  end

  defp end_match(%{match: match} = state, outcome) do
    build = :tactics |> Application.fetch_env!(Matches) |> Keyword.fetch!(:build)
    {:ok, _} = match |> Match.record(outcome, build) |> Matches.record()

    for player <- players(state), do: send_to(player, :ended, Match.ended_payload(match, player.side, outcome))

    players =
      Map.new(state.players, fn {token, player} ->
        player = %{player | char_id: nil}
        {token, if(player.pid, do: player, else: start_drop_timer(player))}
      end)

    state = unready_all(%{state | players: players, match: nil, phase_timer: nil, last_outcome: outcome})
    announce_lobby(state)
    state
  end

  defp send_to_squad(state, side, event, payload, except \\ nil) do
    for player <- players(state), player.side == side, player.token != except, do: send_to(player, event, payload)
  end
end
