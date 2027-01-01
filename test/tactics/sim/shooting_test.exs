defmodule Tactics.Sim.ShootingTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim

  @people %{1 => :a, 2 => :b}

  defp pct(state, plans, step) do
    %{trace: trace} = Sim.resolve(state, plans)
    [shot] = Enum.at(trace, step - 1).shots
    shot.pct
  end

  describe "the chance to hit" do
    test "falls evenly with the distance" do
      for {distance, pct} <- [{1, 90}, {4, 90}, {5, 85}, {9, 65}, {13, 45}, {14, 40}] do
        row = "1" <> String.duplicate(".", distance - 1) <> "2"
        assert pct(start([row], @people), %{1 => steps([["shot", [distance, 0]]])}, 1) == pct
      end

      # 5 tiles each way are 7.07, which counts as 7.0
      diagonal =
        for y <- 0..5,
            do: String.duplicate(".", y) <> Enum.at(["1", ".", ".", ".", ".", "2"], y) <> String.duplicate(".", 5 - y)

      assert pct(start(diagonal, @people), %{1 => steps([["shot", [5, 5]]])}, 1) == 75
    end

    test "is less for a target in cover, which counts only right next to it and on its side" do
      shot = %{1 => steps([["shot", [4, 0]]])}
      assert pct(start(["1..o2"], @people), shot, 1) == 60
      assert pct(start(["1.o.2"], @people), shot, 1) == 90
      assert pct(start(["1o..2"], @people), shot, 1) == 90
      assert pct(start(["1...2o"], @people), shot, 1) == 90
      assert pct(start(["1...2", "...o."], @people), shot, 1) == 90
      # 4.47 tiles count as 4.4, and take 2 off. The line from (0, 0) to (4, 2) runs between (3, 1) and (3, 2).
      assert pct(start(["1....", "...o.", "....2"], @people), %{1 => steps([["shot", [4, 2]]])}, 1) == 58
      assert pct(start(["1....", ".....", "...o2"], @people), %{1 => steps([["shot", [4, 2]]])}, 1) == 58
    end

    test "is less for a target that moved in this step, and lesser still if it sprinted" do
      state = ["1.....", "2....."] |> start(@people) |> play()
      shots = fn tile -> steps([["shot", tile], ["shot", tile]]) end

      walk = %{1 => shots.([1, 1]), 2 => steps([["move", [1, 0]]])}
      assert pct(state, walk, 1) == 70
      assert pct(state, walk, 2) == 90

      sprint = %{1 => shots.([2, 1]), 2 => steps([["sprint", [[1, 0], [1, 0]]]])}
      assert pct(state, sprint, 1) == 55
      assert pct(state, sprint, 2) == 90
    end

    test "stays within its bounds" do
      state = start(["1............o2"], @people, constants: [cover_penalty_pct: 90])
      assert pct(state, %{1 => steps([["shot", [14, 0]]])}, 1) == 5

      state = start(["12"], @people, constants: [hit_near_pct: 100])
      assert pct(state, %{1 => steps([["shot", [1, 0]]])}, 1) == 95
    end

    test "is how often shots hit" do
      hits =
        Enum.count(1..2000, fn seed ->
          state = start(["1........2"], @people, seed: seed)
          state |> play(%{1 => steps([["shot", [9, 0]]])}) |> health(2) == 60
        end)

      assert_in_delta hits / 2000, 0.65, 0.05
    end
  end

  describe "manual shots" do
    test "hit whoever is on the tile after the moves" do
      state = start(["1....", "...2."], @people, constants: certain())
      there = steps([["move", [1, -1]]])
      assert state |> play(%{1 => steps([["shot", [4, 0]]]), 2 => there}) |> health(2) == 60
      assert state |> play(%{1 => steps([["shot", [3, 1]]]), 2 => there}) |> health(2) == 100
    end

    test "hit nothing without a line of sight, out of range, or on one's own team" do
      shot = fn tile -> %{1 => steps([["shot", tile]])} end
      hurt? = fn state, tile -> state |> play(shot.(tile)) |> health(2) < 100 end

      refute hurt?.(start(["1#2"], @people, constants: certain()), [2, 0])
      refute hurt?.(start(["1+2"], @people, constants: certain()), [2, 0])
      refute hurt?.(start(["1..............2"], @people, constants: certain()), [15, 0])
      refute hurt?.(start(["1.2"], %{1 => :a, 2 => :a}, constants: certain()), [2, 0])
    end

    test "are not stopped by other characters" do
      state = start(["132"], %{1 => :a, 2 => :b, 3 => :b}, constants: certain())
      after_turn = play(state, %{1 => steps([["shot", [2, 0]]])})
      assert {health(after_turn, 2), health(after_turn, 3)} == {60, 100}
    end
  end

  describe "cones" do
    defp covered(width) do
      row = String.duplicate(".", 20)
      rows = List.duplicate(row, 7) ++ ["1" <> String.duplicate(".", 19)] ++ List.duplicate(row, 7)
      state = start(rows, %{1 => :a})
      [cone] = preview!(state, 1, [["overwatch", [3, 7], width]]).cones
      MapSet.new(cone.tiles)
    end

    test "cover what their width allows, up to the range" do
      for {width, in_it, out_of_it} <- [
            {"narrow", [[1, 7], [4, 8], [4, 6], [8, 9]], [[3, 8], [7, 9], [4, 9]]},
            {"medium", [[2, 8], [2, 6], [4, 9]], [[1, 8], [3, 9]]},
            {"wide", [[1, 8], [5, 12], [5, 2]], [[4, 12], [0, 8]]}
          ] do
        tiles = covered(width)
        assert MapSet.subset?(MapSet.new([[14, 7] | in_it]), tiles)
        assert MapSet.disjoint?(MapSet.new([[0, 7], [15, 7] | out_of_it]), tiles)
      end
    end

    test "cover only what their owner has a line of sight to" do
      state = start(["1..#..", "......"], %{1 => :a})
      [cone] = preview!(state, 1, [["overwatch", [5, 0], "wide"]]).cones
      assert [2, 0] in cone.tiles
      refute [5, 0] in cone.tiles
    end

    test "fire once a step from the step after the setup, and then from step 1" do
      state = start(["1...2"], @people, constants: certain(health: 1000))
      plan = plan!(state, 1, [["overwatch", [4, 0], "medium"]])
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => plan})
      assert shots(trace) == for(step <- 3..8, do: {step, 1, 2})
      assert health(state, 2) == 1000 - 6 * 40

      assert shots(Sim.resolve(state, %{}).trace) == for(step <- 1..8, do: {step, 1, 2})
    end

    test "fire at the nearest enemy, and the lowest number among equals" do
      people = %{1 => :a, 2 => :b, 3 => :b, 4 => :b, 5 => :a}
      state = start(["...2.", ".5...", "1...4", ".....", "...3."], people, constants: certain(health: 1000))
      plan = plan!(state, 1, [["overwatch", [4, 2], "wide"]])
      assert [{4, 1, 2} | _] = shots(Sim.resolve(state, %{1 => plan}).trace)

      # Once 2 has gone, 3 is nearer than 4.
      away = steps(List.duplicate(["wait"], 4) ++ [["move", [-1, 0]], ["move", [-1, 0]]])
      assert {6, 1, 3} in shots(Sim.resolve(state, %{1 => plan, 2 => away}).trace)
    end

    test "can be crossed before they are armed" do
      rows = ["#2######", "1.......", "#.######"]
      state = start(rows, @people, constants: certain())
      plan = plan!(state, 1, [["overwatch", [5, 1], "medium"]])
      across = [["move", [0, 1]], ["move", [0, 1]]]
      assert state |> play(%{1 => plan, 2 => steps(across)}) |> health(2) == 100
      assert state |> play(%{1 => plan, 2 => steps([["wait"] | across])}) |> health(2) == 100
      assert state |> play(%{1 => plan, 2 => steps([["wait"], ["wait"] | across])}) |> health(2) == 60
    end

    test "a door that opens lets a cone fire in the same step" do
      state = start(["1..+2"], @people, constants: certain())
      plan = plan!(state, 1, [["overwatch", [4, 0], "narrow"]])
      trace = Sim.resolve(state, %{1 => plan, 2 => steps([["wait"], ["wait"], ["open", [-1, 0]]])}).trace
      assert [{3, 1, 2} | _] = shots(trace)
    end
  end

  describe "damage" do
    test "is taken at once, so two can kill each other" do
      state = start(["1...2"], @people, constants: certain(health: 40))
      plans = %{1 => steps([["shot", [4, 0]]]), 2 => steps([["shot", [0, 0]]])}
      %{state: state, trace: [first | _]} = Sim.resolve(state, plans)
      assert first.deaths == [1, 2]
      assert {health(state, 1), health(state, 2)} == {0, 0}
    end

    test "adds up, and three hits kill" do
      state = start(["1.2.3"], %{1 => :a, 2 => :b, 3 => :a}, constants: certain())
      shoot = steps([["shot", [2, 0]], ["shot", [2, 0]]])
      trace = Sim.resolve(state, %{1 => shoot, 3 => shoot}).trace
      assert [20, 0 | _] = Enum.map(trace, & &1.characters[2].health)
      assert [[], [2], [] | _] = Enum.map(trace, & &1.deaths)
    end

    test "the dead do nothing more, and do not block the way" do
      state = start(["1.2.", "...."], @people, constants: certain(health: 40))

      plans = %{
        1 => steps([["shot", [2, 0]], ["move", [1, 0]], ["move", [1, 0]]]),
        2 => steps([["wait"], ["shot", [0, 0]]])
      }

      %{state: state, trace: trace} = Sim.resolve(state, plans)
      assert shots(trace) == [{1, 1, 2}]
      assert tile(state, 1) == [2, 0]
      assert tile(state, 2) == [2, 0]
      assert health(state, 1) == 40
    end

    test "hostiles do not shoot each other" do
      people = %{1 => :a, 2 => {:sentry, facing: [1, 0]}, 3 => {:sentry, facing: [-1, 0]}}
      state = start(["2..3", "####", "1..."], people, constants: certain())

      {state, _} =
        Enum.reduce(1..3, {state, %{}}, fn _, {state, memories} ->
          {plans, memories} = random_plans(state, memories)
          {play(state, plans), memories}
        end)

      assert state.characters[2].cone
      assert {health(state, 2), health(state, 3)} == {100, 100}
    end
  end
end
