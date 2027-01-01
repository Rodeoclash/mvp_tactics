defmodule Tactics.MatchesTest do
  use Tactics.DataCase, async: true

  import Tactics.SimHelpers, only: [constants: 0, full_roster: 0, random_plans: 2, yard01: 0]

  alias Tactics.Matches
  alias Tactics.Matches.Match
  alias Tactics.Sim

  defp played(turns) do
    :rand.seed(:exsss, 7)
    {:ok, state} = Sim.new(constants(), yard01(), 42, full_roster())

    {turns, _} =
      Enum.map_reduce(1..turns, {state, %{}}, fn _, {state, memories} ->
        {plans, memories} = random_plans(state, memories)
        %{state: state} = Sim.resolve(state, plans)
        {%{plans: plans, hash: Sim.hash(state)}, {state, memories}}
      end)

    %{
      build: "0123456789abcdef0123456789abcdef01234567",
      constants: constants(),
      map: "yard01",
      seed: 42,
      roster: full_roster(),
      turns: turns,
      outcome: {:won, :hostile}
    }
  end

  test "a record comes back as it was, and plays again the same" do
    record = played(6)
    {:ok, id} = Matches.record(record)

    assert {:ok, fetched} = Matches.fetch(id)
    assert fetched == %{record | constants: Enum.sort(record.constants)}
    assert :ok = Matches.verify(fetched)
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
    assert %{"format" => 1, "build" => build, "turns" => turns} = demo
    assert build == record.build

    # It is the file that is played, so one that was changed does not pass.
    changed = put_in(demo["turns"], List.replace_at(turns, 3, %{Enum.at(turns, 3) | "plans" => %{}}))
    assert changed |> Jason.encode!() |> Matches.read_demo!() |> Matches.verify() == {:error, {:turn, 4}}
  end

  test "a demo of another format is not read" do
    {:ok, id} = Matches.record(played(1))
    {:ok, %{json: json}} = Matches.fetch_demo(id)
    other = json |> Jason.decode!() |> Map.put("format", 2) |> Jason.encode!()
    assert_raise ArgumentError, fn -> Matches.read_demo!(other) end
  end

  # As the commit before the columns does while the new one migrates.
  test "a row without a format and a build gets them" do
    row = Map.take(Match.from_record(played(1)), [:map, :seed, :outcome, :constants, :roster, :turns])
    now = DateTime.utc_now(:second)
    {1, [%{id: id}]} = Repo.insert_all(Match, [Map.put(row, :inserted_at, now)], returning: [:id])

    assert [%{id: ^id, format: 1, build: "unknown"}] = Matches.list(1)
    assert {:ok, %{json: json}} = Matches.fetch_demo(id)
    assert :ok = json |> Matches.read_demo!() |> Matches.verify()
  end

  test "the list has the newest first, and no more than asked for" do
    record = played(2)
    draw = %{record | outcome: :draw, turns: [], roster: Enum.take(record.roster, 5)}
    [_, second, third] = for record <- [record, record, draw], do: elem(Matches.record(record), 1)

    assert [newest, %{id: ^second} = older] = Matches.list(2)
    assert %{id: ^third, outcome: :draw, turns: 0, squads: %{a: 4, b: 1}, hostiles: 0} = newest
    assert %{outcome: {:won, :hostile}, turns: 2, squads: %{a: 4, b: 4}, hostiles: 8, map: "yard01"} = older
    assert older.build == record.build
  end

  test "a record that was changed fails at the turn that was changed" do
    record = played(4)
    wait = List.duplicate(["wait"], 8)

    # Allowed by the rules, but not what was played.
    walk = %{"hold" => false, "steps" => [["move", [0, 1]] | tl(wait)]}
    assert verify_with(record, 2, walk) == {:error, {:turn, 3}}

    # Not allowed by the rules.
    assert verify_with(record, 1, %{"hold" => false, "steps" => []}) == {:error, {:turn, 2}}
  end

  defp verify_with(record, index, plan) do
    # A hostile lives on a route with room around it.
    turns = List.update_at(record.turns, index, &put_in(&1.plans[9], plan))
    {:ok, id} = Matches.record(%{record | turns: turns})
    {:ok, fetched} = Matches.fetch(id)
    Matches.verify(fetched)
  end

  test "there is nothing to fetch without a record" do
    assert {:error, :not_found} = Matches.fetch(0)
    assert {:error, :not_found} = Matches.fetch_demo(0)
  end
end
