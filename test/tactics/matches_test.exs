defmodule Tactics.MatchesTest do
  use Tactics.DataCase, async: true

  import Tactics.SimHelpers, only: [constants: 0, full_roster: 0, random_plans: 2, yard01: 0]

  alias Tactics.Matches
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
    assert :ok = Matches.verify(id)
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
    Matches.verify(id)
  end

  test "there is nothing to fetch or verify without a record" do
    assert {:error, :not_found} = Matches.fetch(0)
    assert {:error, :not_found} = Matches.verify(0)
  end
end
