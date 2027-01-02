defmodule Tactics.RoomsTest do
  # Not async: a room writes its match to the database from its own process.
  use Tactics.DataCase, async: false

  import Tactics.RoomHelpers
  import Tactics.SimHelpers, only: [constants: 0, draft: 1]

  alias Tactics.Matches
  alias Tactics.Matches.Match
  alias Tactics.Rooms
  alias Tactics.Sim

  @long 60_000

  describe "the lobby" do
    test "seats players up to the size of a squad and of the room" do
      room = room(team_size: 1)
      {_, [lobby: lobby]} = connect(room, "ann")
      assert %{players: [%{id: you, name: "Ann", side: nil, gun: "smg", ready: false, connected: true}], you: you} = lobby
      assert lobby.squads == [:a, :b, :c, :d]
      for token <- ["bob", "cat", "dan"], do: connect(room, token)

      assert :ok = act(room, "ann", {:side, :a})
      assert {:error, :full} = act(room, "bob", {:side, :a})

      for side <- [:hostile, :e, nil], action <- [:side, :add_bot] do
        assert {:error, :not_now} = act(room, "bob", {action, side})
      end

      for {token, side} <- [{"bob", :d}, {"cat", :b}, {"dan", :c}], do: assert(:ok = act(room, token, {:side, side}))
      assert_receive {"ann", :lobby, %{players: [%{side: :a}, %{side: :d}, %{side: :b}, %{side: :c}], can_start: true}}

      assert {:error, :full} = Rooms.join(room, "eve", "Eve", self())
      assert :ok = act(room, "bob", :leave)
      assert {:ok, _} = Rooms.join(room, "eve", "Eve", self())
    end

    test "takes hostiles up to the limit, and gives them back" do
      room = room(max_hostiles: 1)
      connect(room, "ann")

      assert :ok = act(room, "ann", {:add_hostile, :hunter})
      assert {:error, :full} = act(room, "ann", {:add_hostile, :hunter})
      assert_receive {"ann", :lobby, %{hostiles: [%{id: id, kind: :hunter}]}}
      assert :ok = act(room, "ann", {:remove_hostile, id})
      assert_receive {"ann", :lobby, %{hostiles: []}}
    end

    test "takes bots as long as the squad has a place, which players and bots share" do
      room = room(team_size: 2)
      connect(room, "ann")
      connect(room, "bob")
      assert :ok = act(room, "ann", {:side, :a})
      assert :ok = act(room, "bob", {:side, :b})
      assert :ok = act(room, "bob", {:ready, true})

      # Another setup takes back Ready.
      assert :ok = act(room, "ann", {:add_bot, :a})
      assert_receive {"bob", :lobby, %{bots: [%{id: bot, side: :a, gun: "smg"}], players: [_, %{ready: false}]}}
      assert {:error, :full} = act(room, "ann", {:add_bot, :a})
      assert {:error, :full} = act(room, "bob", {:side, :a})

      assert :ok = act(room, "bob", {:remove_bot, bot})
      assert :ok = act(room, "bob", {:side, :a})
      assert {:error, :full} = act(room, "ann", {:add_bot, :a})
    end

    test "does not start a match of bots alone" do
      room = room()
      {ann, _} = connect(room, "ann")
      for side <- [:a, :b], do: :ok = act(room, "ann", {:add_bot, side})
      # Ann has no side yet.
      assert_receive {"ann", :lobby, %{bots: [_, _], can_start: false}}
      assert :ok = act(room, "ann", {:side, :a})
      assert_receive {"ann", :lobby, %{can_start: true}}

      assert :ok = act(room, "ann", :leave)
      disconnect(room, ann)
      assert %{match: nil} = :sys.get_state(room_pid(room))
    end

    test "lets each player pick a gun, which takes back no Ready, and tells what hostiles carry" do
      room = room()
      {_, [lobby: lobby]} = connect(room, "ann")
      assert lobby.guns == Sim.guns(constants())
      connect(room, "bob")
      for token <- ["ann", "bob"], do: :ok = act(room, token, {:side, :a})
      for kind <- [:patrol, :hunter], do: :ok = act(room, "ann", {:add_hostile, kind})
      :ok = act(room, "bob", {:ready, true})

      assert {:error, :no_such_gun} = act(room, "ann", {:gun, "bow"})
      assert :ok = act(room, "ann", {:gun, "rifle"})
      assert_receive {"bob", :lobby, %{players: [%{gun: "rifle", ready: false}, %{gun: "smg", ready: true}]} = lobby}
      assert [%{gun: "smg"}, %{gun: "shotgun"}] = lobby.hostiles

      :ok = act(room, "ann", {:ready, true})
      assert_receive {"ann", :planning, %{view: %{own: [%{id: 1, gun: "rifle"}, %{id: 2, gun: "smg"}]}} = planning}
      assert planning.preview.gun.id == "rifle"
      assert planning.guns == lobby.guns
      assert planning.constants |> Map.keys() |> Enum.sort() == [:move_max, :sight_arc_deg, :sight_range, :steps_per_turn]
      assert {:error, :not_now} = act(room, "ann", {:gun, "smg"})
    end

    test "lets anybody pick one of the maps, which takes back Ready, and plays that one" do
      room = room(max_turns: 1)
      {_, [lobby: lobby]} = connect(room, "ann")
      assert %{map: "yard01", maps: [%{id: "yard01", name: "Yard"}, %{id: "office01", name: "Office"}]} = lobby
      connect(room, "bob")
      for token <- ["ann", "bob"], do: :ok = act(room, token, {:side, :a})
      :ok = act(room, "ann", {:add_hostile, :hunter})
      :ok = act(room, "bob", {:ready, true})

      for map <- ["../types", "yard02", nil], do: assert({:error, :no_such_map} = act(room, "ann", {:map, map}))
      assert :ok = act(room, "ann", {:map, "office01"})
      assert_receive {"bob", :lobby, %{map: "office01", players: [_, %{ready: false}]}}

      for token <- ["ann", "bob"], do: :ok = act(room, token, {:ready, true})
      assert_receive {"ann", :planning, %{view: %{map: map, glass: [_ | _]}}}
      assert map.levels == Sim.view(office_state(), :a).map.levels
      assert {:error, :not_now} = act(room, "ann", {:map, "yard01"})

      for token <- ["ann", "bob"], do: :ok = act(room, token, {:ready, true})
      assert_receive {"ann", :ended, _}
      assert %Match{id: id, map: "office01"} = Repo.one!(Match)
      assert {:ok, record} = Matches.fetch(id)
      assert :ok = Matches.verify(record)
      # The room keeps its map.
      assert_receive {"ann", :lobby, %{map: "office01", last_outcome: :draw}}
    end

    test "takes a new name, trimmed and cut, and keeps the old one for a blank" do
      room = room()
      connect(room, "ann")
      assert :ok = act(room, "ann", {:name, "  Annabel the Second of Her Name "})
      assert_receive {"ann", :lobby, %{players: [%{name: "Annabel the Second o"}]}}
      assert :ok = act(room, "ann", {:name, "   "})
      assert_receive {"ann", :lobby, %{players: [%{name: "Annabel the Second o"}]}}

      :ok = act(room, "ann", {:side, :a})
      :ok = act(room, "ann", {:add_hostile, :hunter})
      :ok = act(room, "ann", {:ready, true})
      assert {:error, :not_now} = act(room, "ann", {:name, "Bea"})
    end

    test "starts when everybody is ready and two sides have somebody" do
      room = room()
      connect(room, "ann")
      connect(room, "bob")

      assert {:error, :not_now} = act(room, "ann", {:ready, true})
      for token <- ["ann", "bob"], do: :ok = act(room, token, {:side, :a})
      for token <- ["ann", "bob"], do: :ok = act(room, token, {:ready, true})
      refute_received {_, :planning, _}

      # Another setup takes back Ready, so nobody is rushed into it.
      assert :ok = act(room, "ann", {:add_hostile, :hunter})
      assert :ok = act(room, "ann", {:ready, true})
      refute_received {_, :planning, _}
      assert :ok = act(room, "bob", {:ready, true})

      assert_receive {"ann", :planning,
                      %{
                        turn: 1,
                        you: 1,
                        draft: %{"move" => nil, "aim" => nil},
                        team: [%{id: 2}],
                        names: %{1 => "Ann", 2 => "Bob"}
                      }}

      assert_receive {"bob", :planning, %{turn: 1, you: 2, seconds_left: nil}}
    end

    test "knows only its own players, and closes when nobody has been there for a while" do
      assert {:error, :not_found} = Rooms.join("nowhere", "ann", "Ann", self())

      room = room(empty_room_ttl_seconds: 1)
      assert {:error, :not_found} = act(room, "ann", :leave)
      {ann, _} = connect(room, "ann")
      monitor = Process.monitor(room_pid(room))

      refute_receive {:DOWN, ^monitor, _, _, _}, 1200
      disconnect(room, ann)
      assert_receive {:DOWN, ^monitor, _, _, :normal}, 2000
      assert {:error, :not_found} = Rooms.join(room, "ann", "Ann", self())
    end
  end

  describe "a match" do
    test "of one player against hostiles runs to its end, and is recorded" do
      room = room()
      start_match(room, [{"ann", :a}], [:hunter, :hunter, :patrol, :hunter, :patrol, :hunter])

      {turns, outcome} = play_to_the_end(room, "ann", draft([17, 14]))

      assert_receive {"ann", :lobby, %{last_outcome: ^outcome, players: [%{ready: false}]}}
      assert %Match{id: id} = Repo.one!(Match)
      assert {:ok, %{outcome: ^outcome, turns: recorded} = record} = Matches.fetch(id)
      assert length(recorded) == turns
      assert :ok = Matches.verify(record)

      # The room can be played again.
      assert :ok = act(room, "ann", {:ready, true})
      assert_receive {"ann", :planning, %{turn: 1}}
    end

    test "is a draw after the last turn" do
      room = room(max_turns: 2)
      start_match(room, [{"ann", :a}, {"bob", :b}], [])
      for _ <- 1..2, token <- ["ann", "bob"], do: wait_and_ready(room, token)

      assert_receive {"ann", :ended, %{outcome: :draw, view: %{side: :a, turn: 3}}}
      assert_receive {"bob", :ended, %{outcome: :draw, view: %{side: :b}}}
    end

    test "takes drafts only while planning, and keeps the last one that the rules allow" do
      room = room(playback_step_ms: @long)
      connect(room, "ann")
      assert {:error, :not_now} = act(room, "ann", {:draft, draft(nil)})
      start_match(room, [{"ann", :a}, {"bea", :a}, {"bob", :b}], [])

      walk = draft([3, 11])
      assert {:ok, %{end: %{tile: [3, 11]}} = preview} = act(room, "ann", {:draft, walk})
      assert_receive {"bea", :team_draft, %{id: 1, preview: ^preview}}
      refute_received {"ann", :team_draft, _}
      refute_received {"bob", :team_draft, _}

      assert {:error, :not_walkable} = act(room, "ann", {:draft, draft([0, 0])})
      assert {:error, :invalid_draft} = act(room, "ann", {:draft, %{}})
      assert {:ok, %{end: %{tile: [4, 11]}}} = act(room, "ann", {:probe, draft([4, 11])})
      assert {:error, :not_now} = act(room, "ann", {:side, :b})
      refute_received {"bea", :team_draft, _}

      assert :ok = act(room, "ann", {:ready, true})
      assert_receive {"bea", :ready, %{ready: [1]}}
      refute_received {"bob", :ready, _}
      assert {:error, :not_now} = act(room, "ann", {:draft, draft(nil)})
      assert :ok = act(room, "ann", {:ready, false})
      assert {:ok, _} = act(room, "ann", {:draft, walk})

      # It ends as soon as the last of them is ready.
      for token <- ["ann", "bea"], do: :ok = act(room, token, {:ready, true})
      refute_received {_, :action, _}
      assert :ok = act(room, "bob", {:ready, true})
      assert_receive {"ann", :action, %{turn: 1, step_ms: @long, steps: steps}}
      assert %{own: [%{id: 1, tile: [3, 11]}, _]} = List.last(steps)

      assert {:error, :not_now} = act(room, "ann", {:draft, walk})
      assert {:error, :not_now} = act(room, "ann", {:probe, walk})
      assert {:error, :not_now} = act(room, "ann", {:ready, true})
    end

    test "goes on with the latest drafts when the time is up" do
      room = room(planning_seconds: 1, playback_step_ms: @long)
      start_match(room, [{"ann", :a}], [:hunter])
      assert_receive {"ann", :planning, %{seconds_left: 1}}

      assert {:ok, _} = act(room, "ann", {:draft, draft([4, 11])})
      assert {:ok, _} = act(room, "ann", {:draft, draft([3, 11])})
      assert_receive {"ann", :action, %{steps: steps}}, 2000
      assert %{own: [%{tile: [3, 11]}]} = List.last(steps)
    end
  end

  test "a match of four squads sends each of them its own, and is recorded" do
    room = room(max_turns: 2)
    players = [{"ann", :a}, {"bob", :b}, {"cat", :c}, {"dan", :d}]
    start_match(room, players, [:hunter], [:a, :b, :c, :d])

    for turn <- 1..2 do
      for {{token, side}, seat} <- Enum.with_index(players) do
        [you, bot] = [2 * seat + 1, 2 * seat + 2]
        assert_receive {^token, :planning, %{turn: ^turn, you: ^you, view: view, team: [%{id: ^bot}], ready: [^bot]}}
        assert %{side: ^side, own: [%{id: ^you}, %{id: ^bot}]} = view
        :ok = act(room, token, {:ready, true})
      end

      for {token, _} <- players do
        assert_receive {^token, :action, %{turn: ^turn, steps: steps}}
        assert Enum.all?(steps, &(length(&1.own) == 2))
      end
    end

    for {token, _} <- players, do: assert_receive({^token, :ended, %{outcome: :draw}})
    assert {:ok, record} = Matches.fetch(Repo.one!(Match).id)
    assert record.roster |> Enum.map(& &1.side) |> Enum.uniq() == [:a, :b, :c, :d, :hostile]
    assert :ok = Matches.verify(record)
  end

  describe "a match with bots" do
    test "shows their plans to their squad alone, waits for none of them, and is recorded" do
      room = room(max_turns: 4)
      start_match(room, [{"ann", :a}, {"bob", :b}], [:patrol, :hunter], [:a, :a, :b])

      for turn <- 1..4 do
        assert_receive {"ann", :planning, %{turn: ^turn, you: 1, step_ms: 0} = planning}
        assert %{team: [%{id: 2, preview: %{steps: _}}, %{id: 3}], ready: [2, 3]} = planning
        assert %{1 => "Ann", 2 => "Bot 2", 3 => "Bot 3"} = planning.names
        assert [%{kind: :player}, %{kind: :bot}, %{kind: :bot}] = planning.view.own
        assert_receive {"bob", :planning, %{turn: ^turn, you: 4, team: [%{id: 5, preview: theirs}], ready: [5]}}

        {:ok, _} = act(room, "ann", {:draft, draft([2 + 4 * turn, 17])})
        for token <- ["ann", "bob"], do: :ok = act(room, token, {:ready, true})

        # What was shown is what it does, unless somebody stops it.
        assert_receive {"bob", :action, %{turn: ^turn, steps: steps}}
        assert %{own: [_, %{id: 5, tile: tile}]} = List.last(steps)
        assert tile == theirs.end.tile
      end

      assert {:ok, record} = Matches.fetch(Repo.one!(Match).id)
      assert record.roster |> Enum.map(& &1.kind) |> Enum.take(5) == [:player, :bot, :bot, :player, :bot]
      assert Enum.any?(record.turns, &(&1.plans[2]["move"] != []))
      assert :ok = Matches.verify(record)
    end

    test "has them plan anew with every draft of their player, and tells their squad alone" do
      room = room(playback_step_ms: @long)
      start_match(room, [{"ann", :a}, {"bea", :a}, {"bob", :b}], [:patrol], [:a, :b])
      assert_receive {"ann", :planning, %{you: 1, team: [_, %{id: 3, preview: first}]}}

      assert {:ok, _} = act(room, "ann", {:probe, draft([5, 15])})
      refute_received {_, :team_draft, _}

      assert {:ok, %{end: %{tile: [5, 15]}}} = act(room, "ann", {:draft, draft([5, 15])})
      # The player whose draft it was gets it too.
      for token <- ["ann", "bea"] do
        assert_receive {^token, :team_draft, %{id: 3, preview: preview}}
        assert preview != first
      end

      assert {:ok, _} = act(room, "ann", {:draft, draft([5, 7])})
      assert_receive {"ann", :team_draft, %{id: 3, preview: last}}
      refute_received {"bob", :team_draft, _}

      # A page that is opened now has the same.
      assert {_, [planning: %{team: [_, %{id: 3, preview: ^last}]}]} = connect(room, "ann")

      for token <- ["ann", "bea", "bob"], do: :ok = act(room, token, {:ready, true})
      assert_receive {"ann", :action, %{steps: steps}}
      assert %{own: [_, _, %{id: 3, tile: tile}]} = List.last(steps)
      assert tile == last.end.tile
    end

    test "has them go ahead until a player has planned, and again once every plan is cleared" do
      room = room(playback_step_ms: @long)
      start_match(room, [{"ann", :a}, {"bea", :a}], [:hunter], [:a])
      assert_receive {"ann", :planning, %{team: [_, %{id: 3, preview: ahead}], ready: [3], reach: reach}}
      # Ahead is east, out of the room that they start in.
      assert [x, _] = ahead.end.tile
      assert x >= 6
      assert [3, 11] in reach
      refute [2, 11] in reach

      assert {:ok, _} = act(room, "ann", {:draft, draft([5, 15])})
      assert_receive {"bea", :team_draft, %{id: 3, preview: with_ann}}
      assert with_ann.end.tile != ahead.end.tile
      assert {:ok, _} = act(room, "bea", {:draft, draft([1, 15])})

      # There is still the plan of the other one.
      assert {:ok, _} = act(room, "ann", {:draft, draft(nil)})
      refute_received {"ann", :team_draft, %{id: 3, preview: ^ahead}}
      assert {:ok, _} = act(room, "bea", {:draft, draft(nil)})
      for token <- ["ann", "bea"], do: assert_receive({^token, :team_draft, %{id: 3, preview: ^ahead}})
    end

    test "plays the plans with which they went ahead if nobody plans" do
      room = room(planning_seconds: 1, max_turns: 1)
      start_match(room, [{"ann", :a}], [:hunter], [:a])
      assert_receive {"ann", :planning, %{turn: 1, team: [%{id: 2, preview: ahead}]}}
      assert_receive {"ann", :action, %{steps: steps}}, 2000
      assert %{own: [%{tile: [2, 11]}, %{id: 2, tile: tile}]} = List.last(steps)
      assert tile == ahead.end.tile
      assert tile != ahead.start.tile

      assert_receive {"ann", :ended, _}
      assert {:ok, %{turns: [%{plans: plans}]} = record} = Matches.fetch(Repo.one!(Match).id)
      assert length(plans[2]["move"]) == length(ahead.move.path)
      assert plans[1] == Sim.empty_plan()
      assert :ok = Matches.verify(record)
    end

    test "plays on by itself once no player is alive" do
      room = room(max_turns: 3)
      start_match(room, [{"ann", :a}], [:hunter], [:a])
      assert_receive {"ann", :planning, %{turn: 1, alive: true}}

      :sys.replace_state(room_pid(room), fn room ->
        # The others last until the end.
        update_in(room.match.state.characters, fn characters ->
          Map.new(characters, fn {id, character} -> {id, %{character | health: if(id == 1, do: 0, else: 100_000)}} end)
        end)
      end)

      :ok = act(room, "ann", {:ready, true})
      for turn <- 2..3, do: assert_receive({"ann", :planning, %{turn: ^turn, alive: false, team: [%{id: 2}], reach: []}})
      assert_receive {"ann", :action, %{turn: 3}}
      assert_receive {"ann", :ended, %{outcome: :draw}}
    end
  end

  test "hostiles are dealt in an order that follows from the seed, and the record has it" do
    kinds = List.duplicate(:hunter, 4) ++ List.duplicate(:patrol, 4)
    people = [%{id: 1, side: :a, kind: :player, name: "Ann", gun: "rifle"}]

    roster = fn seed ->
      opts = [constants: constants(), map: "yard01", max_turns: 1, seed: seed]
      match = Tactics.Rooms.Match.start(people, kinds, opts)
      Tactics.Rooms.Match.record(match, :draw, "dev").roster
    end

    rosters = Enum.map(1..5, roster)
    assert rosters == Enum.map(1..5, roster)
    assert length(Enum.uniq(rosters)) > 1

    for [player | hostiles] <- rosters do
      assert player == %{id: 1, side: :a, kind: :player, gun: "rifle"}
      assert Enum.map(hostiles, & &1.id) == Enum.to_list(2..9)
      assert hostiles |> Enum.map(& &1.kind) |> Enum.sort() == Enum.sort(kinds)
      assert Enum.all?(hostiles, &(&1.gun == Sim.default_gun(constants(), &1.kind)))
    end
  end

  describe "connections" do
    test "a player who comes back gets the place and the draft again, and strangers stay out" do
      room = room(playback_step_ms: @long)
      %{"ann" => ann} = start_match(room, [{"ann", :a}], [:hunter])
      walk = draft([3, 11])
      {:ok, preview} = act(room, "ann", {:draft, walk})

      disconnect(room, ann)
      assert {:error, :match_running} = Rooms.join(room, "bob", "Bob", self())
      {second, snapshot} = connect(room, "ann")
      assert [planning: %{turn: 1, you: 1, draft: ^walk, preview: ^preview}] = snapshot

      :ok = act(room, "ann", {:ready, true})
      assert_receive {"ann", :action, action}

      # The third connection takes over from the second.
      {_, snapshot} = connect(room, "ann")
      :sys.get_state(second)
      assert [planning: %{turn: 1, seconds_left: nil, view: %{turn: 1}}, action: ^action] = snapshot
      assert_receive {"ann", :replaced, %{}}
    end

    test "a player who is away waits, and holds up nobody" do
      room = room(playback_step_ms: @long)
      %{"bea" => bea} = start_match(room, [{"ann", :a}, {"bea", :a}], [:hunter])
      {:ok, _} = act(room, "bea", {:draft, draft([3, 12])})
      :ok = act(room, "ann", {:ready, true})
      refute_received {_, :action, _}

      disconnect(room, bea)
      assert_receive {"ann", :action, %{steps: steps}}
      assert %{own: [_, %{id: 2, tile: [2, 12]}]} = List.last(steps)
    end
  end

  test "a player is told nothing but what the rules show to the squad" do
    room = room(max_turns: 3)
    start_match(room, [{"ann", :a}, {"abe", :a}, {"bob", :b}], [:hunter, :patrol])

    for turn <- 1..3 do
      assert_receive {"ann", :planning, %{turn: ^turn} = planning}
      send(self(), {:seen, planning})
      {:ok, _} = act(room, "bob", {:draft, draft([30, 11])})
      {:ok, _} = act(room, "abe", {:draft, draft([3, 12])})
      for token <- ["bob", "ann", "abe"], do: :ok = act(room, token, {:ready, true})
      assert_receive {"ann", :action, action}
      send(self(), {:seen, action})
    end

    assert_receive {"ann", :ended, ended}

    {:ok, record} = Matches.fetch(Repo.one!(Match).id)
    {:ok, state} = Sim.new(record.constants, Matches.load_map!(record.map), record.seed, record.roster)

    last =
      Enum.reduce(record.turns, state, fn %{plans: plans}, state ->
        %{state: next, trace: trace} = Sim.resolve(state, plans)
        view = Sim.view(state, :a)
        assert %{enemies: [], ghosts: []} = view

        assert_received {:seen, %{view: ^view} = planning}
        assert Map.keys(planning.names) == [1, 2]
        assert [%{id: 2}] = planning.team
        assert planning.ready == []

        steps = Sim.trace_view(state, trace, :a)
        assert_received {:seen, %{steps: ^steps} = action}
        assert Map.keys(action.names) == [1, 2]
        next
      end)

    assert ended == %{outcome: :draw, view: Sim.view(last, :a)}
    assert ids_told("ann") == [1, 2]
  end

  defp office_state do
    {:ok, state} = Sim.new(constants(), Matches.load_map!("office01"), 1, [%{id: 1, side: :a, kind: :player, gun: "smg"}])
    state
  end

  # Of whoever the smaller messages to a player name.
  defp ids_told(token) do
    self()
    |> Process.info(:messages)
    |> elem(1)
    |> Enum.flat_map(fn
      {^token, :team_draft, %{id: id}} -> [id]
      {^token, :ready, %{ready: ready}} -> ready
      _ -> []
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp wait_and_ready(room, token) do
    assert_receive {^token, :planning, _}
    :ok = act(room, token, {:ready, true})
  end

  defp play_to_the_end(room, token, draft, turns \\ 0) do
    receive do
      {^token, :planning, %{turn: turn, alive: true}} ->
        assert turn == turns + 1
        {:ok, _} = act(room, token, {:draft, draft})
        :ok = act(room, token, {:ready, true})
        play_to_the_end(room, token, draft, turn)

      {^token, :ended, %{outcome: outcome}} ->
        {turns, outcome}
    after
      0 -> flunk("The match stands still in turn #{turns}")
    end
  end
end
