defmodule Tactics.SimulationsTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers, only: [constants: 0, squads: 0, yard01: 0]

  alias Tactics.Simulations
  alias Tactics.Simulations.Match

  test "two runs of the same setup give the same report, and another number of matches another" do
    setup = %{
      map: "yard01",
      matches: 6,
      squads: Map.new(squads(), &{&1, ["smg", "rifle", "shotgun"]}),
      hostiles: [:patrol, :hunter]
    }

    report = Simulations.report(setup)
    assert report =~ "| Hostiles | smg, shotgun |"
    assert Simulations.report(setup) == report
    assert Simulations.report(%{setup | matches: 5}) != report
  end

  test "every death is the kill of one shot, and the damage is the health that was lost" do
    guns = ["smg", "smg", "rifle", "shotgun"]
    roster = for {gun, id} <- Enum.with_index(guns ++ guns, 1), do: bot(id, if(id <= 4, do: :a, else: :b), gun)

    for seed <- 1..5 do
      match = Match.play(constants(), yard01(), seed, roster, 40)
      kills = for %{killed: id} when id != nil <- match.shots, do: id
      assert kills != []
      assert Enum.sort(kills) == match.deaths |> Enum.map(& &1.id) |> Enum.sort()
      damage = match.shots |> Enum.map(& &1.damage) |> Enum.sum()
      assert damage in (100 * length(kills))..(100 * length(roster))
    end
  end

  defp bot(id, side, gun), do: %{id: id, side: side, kind: :bot, gun: gun}
end
