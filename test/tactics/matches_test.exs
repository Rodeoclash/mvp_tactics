defmodule Tactics.MatchesTest do
  use Tactics.DataCase, async: true

  import Tactics.SimHelpers, only: [constants: 0, full_roster: 0, random_plans: 2, office01: 0, squads: 0, yard01: 0]

  alias Tactics.Matches
  alias Tactics.Matches.Match
  alias Tactics.Sim

  defp played(turns, name \\ "yard01") do
    map = Map.fetch!(%{"yard01" => yard01(), "office01" => office01()}, name)
    :rand.seed(:exsss, 7)
    {:ok, state} = Sim.new(constants(), map, 42, full_roster())

    {turns, _} =
      Enum.map_reduce(1..turns, {state, %{}}, fn _, {state, memories} ->
        {plans, memories} = random_plans(state, memories)
        %{state: state} = Sim.resolve(state, plans)
        {%{plans: plans, hash: Sim.hash(state)}, {state, memories}}
      end)

    %{
      build: "0123456789abcdef0123456789abcdef01234567",
      constants: constants(),
      map: name,
      seed: 42,
      roster: full_roster(),
      turns: turns,
      outcome: {:won, :hostile}
    }
  end

  test "a record comes back as it was, and plays again the same" do
    record = played(10)
    {:ok, id} = Matches.record(record)

    assert {:ok, fetched} = Matches.fetch(id)
    assert fetched == %{record | constants: Enum.sort(record.constants)}
    assert :ok = Matches.verify(fetched)

    # There were bots who went somewhere, and shots that were heard.
    bots = for %{id: id, kind: :bot} <- fetched.roster, do: id
    assert length(bots) == 4
    for id <- bots, do: assert(Enum.any?(fetched.turns, &(&1.plans[id]["move"] != [])))
    {:ok, state} = Sim.new(fetched.constants, yard01(), fetched.seed, fetched.roster)
    states = Enum.scan(fetched.turns, state, fn %{plans: plans}, state -> Sim.resolve(state, plans).state end)
    assert Enum.any?(states, fn state -> Enum.any?(squads(), &(Sim.view(state, &1).heard != [])) end)
  end

  test "a match in the office plays again the same, with the glass that broke in it" do
    record = played(12, "office01")
    {:ok, id} = Matches.record(record)
    {:ok, %{json: json}} = Matches.fetch_demo(id)
    replayed = Matches.read_demo!(json)
    assert replayed.map == "office01"
    assert :ok = Matches.verify(replayed)

    # Panes broke, bots walked, and shots were heard without the shooter being seen.
    {:ok, state} = Sim.new(replayed.constants, office01(), replayed.seed, replayed.roster)
    states = Enum.scan(replayed.turns, state, fn %{plans: plans}, state -> Sim.resolve(state, plans).state end)
    last = List.last(states)
    assert Enum.any?(office01().panes, &(&1 in last.open))
    assert Enum.any?(replayed.turns, &(&1.plans[4]["move"] != []))
    assert Enum.any?(states, fn state -> Sim.view(state, :a).heard != [] end)

    # A pane is part of the state, and so of its hash.
    assert Sim.hash(last) != Sim.hash(%{last | open: MapSet.difference(last.open, MapSet.new(office01().panes))})
  end

  test "a demo has all of the record, and plays again the same" do
    record = played(6)
    {:ok, id} = Matches.record(record)
    {:ok, fetched} = Matches.fetch(id)

    {:ok, %{json: json}} = Matches.fetch_demo(id)
    assert Matches.read_demo!(json) == fetched
    assert :ok = json |> Matches.read_demo!() |> Matches.verify()

    demo = Jason.decode!(json)
    assert demo |> Map.keys() |> Enum.sort() == ~w(build constants format map outcome roster seed turns)
    assert %{"format" => 5, "build" => build, "turns" => turns} = demo
    assert build == record.build
    assert Enum.map(demo["roster"], & &1["gun"]) == Enum.map(record.roster, & &1.gun)

    # It is the file that is played, so one that was changed does not pass.
    changed = put_in(demo["turns"], List.replace_at(turns, 3, %{Enum.at(turns, 3) | "plans" => %{}}))
    assert changed |> Jason.encode!() |> Matches.read_demo!() |> Matches.verify() == {:error, {:turn, 4}}
  end

  test "a demo of another format is not read" do
    {:ok, id} = Matches.record(played(1))
    {:ok, %{json: json}} = Matches.fetch_demo(id)
    other = json |> Jason.decode!() |> Map.put("format", 3) |> Jason.encode!()
    assert_raise ArgumentError, fn -> Matches.read_demo!(other) end
  end

  # The plan and the constants of a match from before guns, as its row has them.
  @old_plan %{"hold" => false, "steps" => List.duplicate(["wait"], 8)}

  # A row without a format and a build is from before those columns.
  test "a match of an older format is listed and can be downloaded, but not played again" do
    row = %{
      map: "yard01",
      seed: 42,
      outcome: "hostile",
      constants: %{steps_per_turn: 8, points_per_turn: 8},
      roster: [%{id: 1, side: :a, kind: :player}, %{id: 2, side: :hostile, kind: :turret}],
      turns: [%{plans: %{1 => @old_plan, 2 => @old_plan}, hash: "abc"}],
      inserted_at: DateTime.utc_now(:second)
    }

    {1, [%{id: id}]} = Repo.insert_all(Match, [row], returning: [:id])

    assert [%{id: ^id, format: 1, build: "unknown", turns: 1, squads: %{a: 1}, hostiles: 1, replays: false}] =
             Matches.list(1)

    assert {:ok, %{json: json}} = Matches.fetch_demo(id)
    assert %{"format" => 1, "turns" => [%{"plans" => %{"1" => @old_plan}}]} = Jason.decode!(json)
    assert_raise ArgumentError, fn -> Matches.read_demo!(json) end

    assert {:ok, record} = Matches.fetch(id)
    assert Matches.verify(record) == {:error, {:turn, 1}}
  end

  test "a match from before bots and hearing is listed and can be downloaded, but not played again" do
    {:ok, id} = Matches.record(played(1))
    guns = for gun <- constants()[:guns], do: Map.delete(gun, "loud")
    old = constants() |> Keyword.delete(:bot_gun) |> Keyword.put(:guns, guns) |> Map.new()
    Repo.update_all(Match, set: [format: 2, constants: old])

    assert [%{id: ^id, format: 2, replays: false}] = Matches.list(1)
    assert {:ok, %{json: json}} = Matches.fetch_demo(id)
    assert_raise ArgumentError, fn -> Matches.read_demo!(json) end
    assert {:ok, record} = Matches.fetch(id)
    assert Matches.verify(record) == {:error, {:turn, 1}}
  end

  test "the list has the newest first, and no more than asked for" do
    record = played(2)
    draw = %{record | outcome: :draw, turns: [], roster: Enum.take(record.roster, 5)}
    [_, second, third] = for record <- [record, record, draw], do: elem(Matches.record(record), 1)

    assert [newest, %{id: ^second} = older] = Matches.list(2)
    assert %{id: ^third, outcome: :draw, turns: 0, hostiles: 0} = newest
    assert newest.squads == %{a: 4, b: 1, c: 0, d: 0}

    assert %{outcome: {:won, :hostile}, turns: 2, replays: true, hostiles: 8, map: "yard01"} = older
    assert older.squads == %{a: 4, b: 4, c: 4, d: 4}
    assert older.build == record.build
  end

  test "a record that was changed fails at the turn that was changed" do
    record = played(4)
    # Allowed by the rules, but not what was played.
    walk = %{"move" => [[0, 1]], "aim" => nil}
    assert verify_with(record, 2, walk) == {:error, {:turn, 3}}

    # Not allowed by the rules.
    assert verify_with(record, 1, %{"move" => [], "aim" => [99, 0]}) == {:error, {:turn, 2}}
  end

  defp verify_with(record, index, plan) do
    # A hostile lives on a route with room around it.
    turns = List.update_at(record.turns, index, &put_in(&1.plans[17], plan))
    {:ok, id} = Matches.record(%{record | turns: turns})
    {:ok, fetched} = Matches.fetch(id)
    Matches.verify(fetched)
  end

  test "there is nothing to fetch without a record" do
    assert {:error, :not_found} = Matches.fetch(0)
    assert {:error, :not_found} = Matches.fetch_demo(0)
  end
end
