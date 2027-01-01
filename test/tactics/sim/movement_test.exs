defmodule Tactics.Sim.MovementTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim

  @east ["move", [1, 0]]
  @west ["move", [-1, 0]]
  @south ["move", [0, 1]]
  @east2 ["sprint", [[1, 0], [1, 0]]]
  @west2 ["sprint", [[-1, 0], [-1, 0]]]
  @south2 ["sprint", [[0, 1], [0, 1]]]

  # Everyone has a full bank. The result is the same whoever has which number and side.
  defp assert_ends(rows, moves, ends) do
    ids = Map.keys(ends)

    for order <- permutations(ids), sides <- [[:a, :b, :a, :b], [:a, :a, :a, :b]] do
      renumber = ids |> Enum.zip(order) |> Map.new()
      rows = Enum.map(rows, &String.replace(&1, ~r/\d/, fn id -> to_string(renumber[String.to_integer(id)]) end))
      people = ids |> Enum.zip(sides) |> Map.new(fn {id, side} -> {renumber[id], side} end)
      state = rows |> start(people) |> play()

      plans = Map.new(moves, fn {id, steps} -> {renumber[id], steps |> List.wrap() |> wrap() |> steps()} end)
      after_turn = play(state, plans)
      assert Map.new(ids, &{&1, tile(after_turn, renumber[&1])}) == ends
    end
  end

  defp wrap([name | _] = step) when is_binary(name), do: [step]
  defp wrap(steps), do: steps

  defp permutations([]), do: [[]]
  defp permutations(list), do: for(x <- list, rest <- permutations(list -- [x]), do: [x | rest])

  test "two who want the same tile both stay" do
    assert_ends(["1.2"], %{1 => @east, 2 => @west}, %{1 => [0, 0], 2 => [2, 0]})
  end

  test "two who want to swap tiles both stay" do
    assert_ends(["12."], %{1 => @east, 2 => @west}, %{1 => [0, 0], 2 => [1, 0]})
  end

  test "a tile that is left in the same step is free" do
    assert_ends(["123."], %{1 => @east, 2 => @east, 3 => @east}, %{1 => [1, 0], 2 => [2, 0], 3 => [3, 0]})
  end

  test "a whole queue stays if the first does not get away" do
    assert_ends(["123#"], %{1 => @east, 2 => @east, 3 => @east}, %{1 => [0, 0], 2 => [1, 0], 3 => [2, 0]})
    assert_ends(["12."], %{1 => @east}, %{1 => [0, 0], 2 => [1, 0]})
    assert_ends(["12.3"], %{1 => @east, 2 => @east, 3 => @west}, %{1 => [0, 0], 2 => [1, 0], 3 => [3, 0]})
  end

  test "three who go around in a circle all get away" do
    moves = %{1 => @east, 2 => @south, 3 => ["move", [-1, -1]]}
    assert_ends(["12", "#3"], moves, %{1 => [1, 0], 2 => [1, 1], 3 => [0, 0]})
  end

  test "who wants a contested tile is stopped even if the other could not have had it" do
    # 2 and 3 want to swap, and 1 wants the tile of 3 too.
    moves = %{1 => @south, 2 => @east, 3 => @west}
    assert_ends([".1", "23"], moves, %{1 => [1, 0], 2 => [0, 1], 3 => [1, 1]})
  end

  test "a character who is stopped carries on from where it stands" do
    moves = %{1 => [@east, @east, @south], 2 => [["wait"], ["move", [1, 0]]]}
    assert_ends(["12...", "....."], moves, %{1 => [1, 1], 2 => [2, 0]})
  end

  test "a sprint is two moves, and keeps the first if the second is stopped" do
    assert_ends(["1..2"], %{1 => @east2}, %{1 => [2, 0], 2 => [3, 0]})
    assert_ends(["1.2"], %{1 => @east2}, %{1 => [1, 0], 2 => [2, 0]})
    assert_ends(["12..."], %{1 => @east2, 2 => @east2}, %{1 => [2, 0], 2 => [3, 0]})
    assert_ends(["12..."], %{1 => @east2, 2 => @east}, %{1 => [0, 0], 2 => [1, 0]})
    assert_ends(["1#..", "2..."], %{2 => @east2}, %{1 => [0, 0], 2 => [2, 1]})
  end

  test "two sprints are stopped where they meet" do
    assert_ends(["1.2"], %{1 => @east2, 2 => @west2}, %{1 => [0, 0], 2 => [2, 0]})
    assert_ends(["1..2"], %{1 => @east2, 2 => @west2}, %{1 => [1, 0], 2 => [2, 0]})
    assert_ends(["1...2"], %{1 => @east2, 2 => @west2}, %{1 => [1, 0], 2 => [3, 0]})
  end

  test "who walks and who sprints to the same tile are both stopped before it" do
    assert_ends(["..2", "1..", "..."], %{1 => @east2, 2 => @south}, %{1 => [1, 1], 2 => [2, 0]})
  end

  test "who sprints across the way of another is not in it by the second half" do
    assert_ends(["2...", "....", "1..."], %{1 => @east2, 2 => @south2}, %{1 => [2, 2], 2 => [0, 2]})
  end

  test "nobody ever shares a tile, whatever the plans" do
    :rand.seed(:exsss, 11)
    people = %{1 => :a, 2 => :a, 3 => :a, 4 => :b, 5 => :b, 6 => :b}
    state = ["123", "...", "456"] |> start(people, constants: [weapon_range: 0, hit_near_range: 0]) |> play()
    direction = fn -> Enum.random(for dx <- -1..1, dy <- -1..1, {dx, dy} != {0, 0}, do: [dx, dy]) end

    Enum.reduce(1..300, state, fn _, state ->
      plans =
        Map.new(people, fn {id, _} ->
          sprints = for _ <- 1..bank(state, id)//1, do: ["sprint", [direction.(), direction.()]]
          {id, steps(sprints ++ [["move", direction.()], ["move", direction.()]])}
        end)

      %{state: state, trace: trace} = Sim.resolve(state, plans)

      for step <- trace do
        tiles = Enum.map(step.characters, fn {_, character} -> character.tile end)
        assert tiles == Enum.uniq(tiles)
      end

      state
    end)
  end

  describe "doors" do
    @people %{1 => :a, 2 => :b}

    test "walking into a closed door opens it, for good" do
      state = start(["1+..", "####", "2..."], @people)
      plan = plan!(state, 1, [["go", [2, 0]]])
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => plan})
      assert [[0, 0], [1, 0], [2, 0] | _] = way(trace, 1)
      assert hd(trace).moves[1] == %{path: [], opened: {1, 0}, stopped: false, facing: {1, 0}}
      assert MapSet.member?(play(state).doors, {1, 0})
    end

    test "a door that somebody else opened first does not throw a plan off" do
      state = start(["13+..", "#####", "2...."], %{1 => :a, 2 => :b, 3 => :a})
      # Both expect it closed. 1 has to wait for 3 to get out of the way first.
      plans = %{
        1 => plan!(state, 1, [["wait"], ["wait"], ["go", [3, 0]]]),
        3 => plan!(state, 3, [["go", [4, 0]]])
      }

      assert [%{action: "wait"}, %{action: "wait"}, %{action: "move"}, %{action: "open"} | _] =
               preview!(state, 1, [["wait"], ["wait"], ["go", [3, 0]]]).steps

      after_turn = play(state, plans)
      assert tile(after_turn, 1) == [3, 0]
      assert tile(after_turn, 3) == [4, 0]
    end

    test "a sprint ends at a closed door and opens it" do
      state = ["1.+.", "####", "2..."] |> start(@people) |> play()
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => steps([@east2])})
      assert tile(state, 1) == [1, 0]
      assert hd(trace).moves[1].opened == {2, 0}
    end

    test "two can open the same door at once" do
      state = start(["1+2"], @people)
      state = play(state, %{1 => steps([["open", [1, 0]]]), 2 => steps([["open", [-1, 0]]])})
      assert MapSet.member?(state.doors, {1, 0})
      assert {tile(state, 1), tile(state, 2)} == {[0, 0], [2, 0]}
    end
  end
end
