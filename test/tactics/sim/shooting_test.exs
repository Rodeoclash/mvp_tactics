defmodule Tactics.Sim.ShootingTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim

  @people %{1 => :a, 2 => :b}

  # Of the shots of 1, which aims at where 2 stands.
  defp chances(state, plans \\ %{}) do
    plans = Map.put(plans, 1, plan!(state, 1, nil, tile(state, 2)))
    for step <- Sim.resolve(state, plans).trace, shot <- step.shots, into: %{}, do: {step.step, shot.pct}
  end

  defp chance(rows, opts \\ []) do
    state = start(rows, @people, Keyword.update(opts, :constants, [health: 1000], &([health: 1000] ++ &1)))
    [pct] = state |> chances() |> Map.values() |> Enum.uniq()
    # It is what the preview says.
    target = tile(state, 2)
    assert (target ++ [pct]) in preview!(state, 1, nil, target).end.chances
    pct
  end

  defp row(distance), do: "1" <> String.duplicate(".", distance - 1) <> "2"

  describe "the chance to hit" do
    test "falls evenly from the near range of the gun to its full range" do
      for {gun, chances} <- [
            {"shotgun", [{1, 95}, {3, 95}, {4, 80}, {6, 50}]},
            {"smg", [{1, 80}, {4, 80}, {7, 58}, {10, 35}]},
            {"rifle", [{1, 90}, {6, 90}, {11, 73}, {16, 55}]}
          ],
          {distance, pct} <- chances do
        assert {gun, distance, chance([row(distance)], guns: %{1 => gun})} == {gun, distance, pct}
      end

      # 5 tiles each way are 7.07, which counts as 7.0
      diagonal =
        for y <- 0..5, do: String.duplicate(".", y) <> Enum.at(~w(1 . . . . 2), y) <> String.duplicate(".", 5 - y)

      assert chance(diagonal) == 58
    end

    test "is less for a target in cover, which counts only right next to it and on its side" do
      assert chance(["1..o2"]) == 50
      for rows <- [["1.o.2"], ["1o..2"], ["1...2o"], ["1...2", "...o."]], do: assert(chance(rows) == 80)
      # 4.47 tiles count as 4.4, and take 3 off. The line from (0, 0) to (4, 2) runs between (3, 1) and (3, 2).
      assert chance(["1....", "...o.", "....2"]) == 47
      assert chance(["1....", ".....", "...o2"]) == 47
    end

    test "is less for a target that moved in this step" do
      state = start(["1...2", "....."], @people, constants: [health: 1000])
      assert %{2 => 60, 3 => 60, 4 => 80} = chances(state, %{2 => way([[-1, 0], [-1, 0], [-1, 0]])})
      # Who tried to move and was stopped did not.
      assert %{2 => 80} = chances(state, %{2 => way([[-1, 0], [0, -1]])})
    end

    test "stays within its bounds" do
      assert chance([row(10)], constants: [hit_min_pct: 36]) == 36
      assert chance([row(1)], constants: [hit_max_pct: 70]) == 70
    end

    test "is how often shots hit" do
      hits =
        Enum.count(1..2000, fn seed ->
          state = start([row(7)], @people, seed: seed, constants: [steps_per_turn: 2])
          state |> play(%{1 => plan!(state, 1, nil, [7, 0])}) |> health(2) == 75
        end)

      assert_in_delta hits / 2000, 0.58, 0.05
    end
  end

  describe "cones" do
    defp covered(gun, range) do
      row = String.duplicate(".", 20)
      rows = List.duplicate(row, 7) ++ ["1" <> String.duplicate(".", 19)] ++ List.duplicate(row, 7)
      guns = for written <- constants()[:guns], do: %{written | "range" => range}
      state = start(rows, %{1 => :a}, guns: %{1 => gun}, constants: [guns: guns])
      MapSet.new(preview!(state, 1, nil, [3, 7]).cone.tiles)
    end

    test "cover what the gun allows to either side, up to its range" do
      for {gun, in_it, out_of_it} <- [
            {"rifle", [[1, 7], [4, 8], [4, 6], [8, 9]], [[3, 8], [7, 9], [4, 9]]},
            {"smg", [[2, 8], [2, 6], [4, 9]], [[1, 8], [3, 9]]},
            {"shotgun", [[1, 8], [5, 12], [5, 2]], [[4, 12], [0, 8]]}
          ] do
        tiles = covered(gun, 14)
        assert MapSet.subset?(MapSet.new([[14, 7] | in_it]), tiles)
        assert MapSet.disjoint?(MapSet.new([[0, 7], [15, 7] | out_of_it]), tiles)
        refute [9, 7] in covered(gun, 8)
      end
    end

    test "cover only what their owner has a line of sight to" do
      state = start(["1..#..", "......"], %{1 => :a}, guns: %{1 => "shotgun"})
      tiles = preview!(state, 1, nil, [5, 0]).cone.tiles
      assert [2, 0] in tiles
      refute [5, 0] in tiles
    end

    test "fire at the nearest enemy, and the lowest number among equals" do
      people = %{1 => :a, 2 => :b, 3 => :b, 4 => :b, 5 => :a}
      rows = ["...2.", ".5...", "1...4", ".....", "...3."]
      state = start(rows, people, guns: %{1 => "shotgun"}, constants: certain(health: 1000))
      plan = plan!(state, 1, nil, [4, 2])
      assert [{2, 1, 2} | _] = shots(Sim.resolve(state, %{1 => plan}).trace)

      # Once 2 has gone, 3 is nearer than 4.
      assert [{2, 1, 3} | _] = shots(Sim.resolve(state, %{1 => plan, 2 => way([[-1, 0], [-1, 0]])}).trace)
    end

    test "can be crossed while they come up, and between two shots" do
      rows = ["..2..###", "1.......", "....####"]
      state = start(rows, @people, constants: certain(), guns: %{1 => "rifle"})
      plan = plan!(state, 1, nil, [5, 1])
      assert state |> play(%{1 => plan, 2 => way([[0, 1], [0, 1]])}) |> health(2) == 100

      # Two steps later, with somebody behind. The rifle fires in step 3, and next in step 5.
      rows = ["..23.###", "1.......", "....####"]
      state = start(rows, %{1 => :a, 2 => :b, 3 => :b}, constants: certain(), guns: %{1 => "rifle"})
      first = way([[-1, 0], [1, 0], [0, 1], [0, 1]])
      second = way([[1, 0], [-1, 0], [1, 0], [-1, 1], [0, 1]])
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => plan, 2 => first, 3 => second})
      assert shots(trace) == [{3, 1, 2}]
      assert {tile(state, 2), tile(state, 3)} == {[2, 2], [3, 2]}
    end

    test "a gun is ready again after its cycle, also if nobody was there to shoot at meanwhile" do
      rows = ["1...2...", "...#####"]
      state = start(rows, @people, constants: certain(health: 1000), guns: %{1 => "rifle"})
      assert [{3, 1, 2}, {5, 1, 2}, {7, 1, 2}] = shots(Sim.resolve(state, %{1 => plan!(state, 1, nil, [4, 0])}).trace)

      # A new aim does not make it ready sooner: it fired in step 2, so it is ready in step 12.
      quick = certain(health: 1000, guns: guns(%{"arm" => 1, "cycle" => 10, "near_pct" => 100, "far_pct" => 100}))
      state = start(rows, @people, constants: quick)
      state = play(state, %{1 => plan!(state, 1, nil, [4, 0])})
      assert %{shots: 1, cone: %{from_step: 2}} = preview!(state, 1, nil, [4, 0])
      assert shots(Sim.resolve(state, %{1 => plan!(state, 1, nil, [4, 0])}).trace) == [{4, 1, 2}]
    end

    test "a door that opens lets a cone fire in the same step" do
      state = start(["1..+.2"], @people, constants: certain())
      trace = Sim.resolve(state, %{1 => plan!(state, 1, nil, [5, 0]), 2 => way([[-1, 0], [-1, 0]])}).trace
      assert [{2, 1, 2} | _] = shots(trace)
    end

    test "hit nobody of their own side, and are not stopped by other characters" do
      state = start(["132"], %{1 => :a, 2 => :b, 3 => :a}, constants: certain())
      after_turn = play(state, %{1 => plan!(state, 1, nil, [2, 0])})
      assert {health(after_turn, 2), health(after_turn, 3)} == {0, 100}
    end
  end

  describe "damage" do
    test "is taken at once, so two can kill each other" do
      state = start(["1...2"], @people, constants: certain(health: 25))
      plans = %{1 => plan!(state, 1, nil, [4, 0]), 2 => plan!(state, 2, nil, [0, 0])}
      %{state: state, trace: [_, second | _] = trace} = Sim.resolve(state, plans)
      assert shots(trace) == [{2, 1, 2}, {2, 2, 1}]
      assert second.deaths == [1, 2]
      assert second.actions == %{1 => "armed", 2 => "armed"}
      assert {health(state, 1), health(state, 2)} == {0, 0}
    end

    test "is that of each gun, and adds up" do
      state = start(["1.2.3"], %{1 => :a, 2 => :b, 3 => :a}, constants: certain(), guns: %{1 => "shotgun", 3 => "smg"})
      trace = Sim.resolve(state, %{1 => plan!(state, 1, nil, [2, 0]), 3 => plan!(state, 3, nil, [2, 0])}).trace
      assert [100, 15, 0 | _] = Enum.map(trace, & &1.characters[2].health)
      assert [[], [], [2], [] | _] = Enum.map(trace, & &1.deaths)
    end

    test "the dead do nothing more, and do not block the way" do
      # 2 is shot in step 2, and lies in the way of 3.
      state = start(["1..2.", "...3."], %{1 => :a, 2 => :b, 3 => :b}, constants: certain(health: 25))
      plans = %{1 => plan!(state, 1, nil, [4, 0]), 2 => way([], [0, 0]), 3 => way([[1, 0], [0, -1], [-1, 0]])}
      %{state: state, trace: trace} = Sim.resolve(state, %{plans | 2 => way([])})
      assert {2, 1, 2} in shots(trace)
      refute Enum.any?(shots(trace), &(elem(&1, 1) == 2))
      assert Enum.at(trace, 2).moves[3].path == [{3, 0}]
      assert {tile(state, 2), health(state, 2)} == {[3, 0], 0}
    end

    test "hostiles do not shoot each other" do
      people = %{1 => :a, 2 => {:sentry, facing: [1, 0]}, 3 => {:sentry, facing: [-1, 0]}}
      state = start(["2..3", "####", "1..."], people, constants: certain())

      {state, _} =
        Enum.reduce(1..3, {state, %{}}, fn _, {state, memories} ->
          {plans, memories} = random_plans(state, memories)
          {play(state, plans), memories}
        end)

      assert cone(state, 2).arming == 0
      assert {health(state, 2), health(state, 3)} == {100, 100}
    end
  end
end
