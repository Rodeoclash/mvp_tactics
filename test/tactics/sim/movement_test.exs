defmodule Tactics.Sim.MovementTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim

  @east [1, 0]
  @west [-1, 0]
  @south [0, 1]

  # The result is the same whoever has which number and side.
  defp assert_ends(rows, ways, ends) do
    ids = Map.keys(ends)

    for order <- permutations(ids), sides <- [[:a, :b, :a, :b], [:a, :a, :a, :b]] do
      renumber = ids |> Enum.zip(order) |> Map.new()
      rows = Enum.map(rows, &String.replace(&1, ~r/\d/, fn id -> to_string(renumber[String.to_integer(id)]) end))
      people = ids |> Enum.zip(sides) |> Map.new(fn {id, side} -> {renumber[id], side} end)
      state = start(rows, people)

      after_turn = play(state, Map.new(ways, fn {id, directions} -> {renumber[id], way(directions)} end))
      assert Map.new(ids, &{&1, tile(after_turn, renumber[&1])}) == ends
    end
  end

  defp permutations([]), do: [[]]
  defp permutations(list), do: for(x <- list, rest <- permutations(list -- [x]), do: [x | rest])

  test "two who want the same tile both stay" do
    assert_ends(["1.2"], %{1 => [@east], 2 => [@west]}, %{1 => [0, 0], 2 => [2, 0]})
  end

  test "two who want to swap tiles both stay" do
    assert_ends(["12."], %{1 => [@east], 2 => [@west]}, %{1 => [0, 0], 2 => [1, 0]})
  end

  test "a tile that is left in the same step is free" do
    assert_ends(["123."], %{1 => [@east], 2 => [@east], 3 => [@east]}, %{1 => [1, 0], 2 => [2, 0], 3 => [3, 0]})
  end

  test "a whole queue stays if the first does not get away" do
    assert_ends(["123#"], %{1 => [@east], 2 => [@east], 3 => [@east]}, %{1 => [0, 0], 2 => [1, 0], 3 => [2, 0]})
    assert_ends(["12."], %{1 => [@east]}, %{1 => [0, 0], 2 => [1, 0]})
    assert_ends(["12.3"], %{1 => [@east], 2 => [@east], 3 => [@west]}, %{1 => [0, 0], 2 => [1, 0], 3 => [3, 0]})
  end

  test "three who go around in a circle all get away" do
    ways = %{1 => [@east], 2 => [@south], 3 => [[-1, -1]]}
    assert_ends(["12", "#3"], ways, %{1 => [1, 0], 2 => [1, 1], 3 => [0, 0]})
  end

  test "who wants a contested tile is stopped even if the other could not have had it" do
    # 2 and 3 want to swap, and 1 wants the tile of 3 too.
    ways = %{1 => [@south], 2 => [@east], 3 => [@west]}
    assert_ends([".1", "23"], ways, %{1 => [1, 0], 2 => [0, 1], 3 => [1, 1]})
  end

  test "a character who is stopped goes no further, although the way is free later" do
    ways = %{1 => [@east, @east, @south], 2 => [@south]}
    assert_ends(["1.3..", "....2", "....."], ways, %{1 => [1, 0], 2 => [4, 2], 3 => [2, 0]})
  end

  test "a character who is stopped keeps facing as it did, and begins to aim in the next step" do
    people = %{1 => :a, 2 => :b}
    state = start(["1.2...", "......"], people, facing: %{1 => [0, 1]})
    plans = %{1 => way([@east, @east, @east], [0, 1])}
    %{state: after_turn, trace: trace} = Sim.resolve(state, plans)
    assert actions(trace, 1) == ~w(move move arm armed armed armed armed armed)
    assert trace |> Enum.take(3) |> Enum.map(& &1.characters[1].facing) == [{1, 0}, {1, 0}, {-1, 1}]
    assert tile(after_turn, 1) == [1, 0]

    assert [%{stopped: false, path: [[1, 0]]}, %{stopped: true, path: [], did: "move"}, %{stopped: false} | _] =
             state |> Sim.trace_view(trace, :a) |> Enum.map(&hd(&1.own))

    # One that is stopped at once has not turned.
    state = start(["12"], people, facing: %{1 => [0, 1]})
    assert state |> play(%{1 => way([@east])}) |> facing(1) == [0, 1]
  end

  test "an enemy whom nobody of the squad sees stops a walk just the same, a tile short" do
    # 1 looks the other way, so its plan leads over 2 as if nobody were there.
    state = start(["...2....1..", "..........."], %{1 => :a, 2 => :b}, constants: certain(sight_arc_deg: 180))
    assert Sim.view(state, :a).enemies == []
    assert %{complete: true, path: path} = preview!(state, 1, [2, 0]).move
    assert [3, 0] in path

    %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, [2, 0])})
    assert {tile(after_turn, 1), tile(after_turn, 2)} == {[4, 0], [3, 0]}
    assert %{stopped: true, path: []} = Enum.at(trace, 4).moves[1]
  end

  test "who is stopped on the very tile to aim at raises no cone" do
    state = start(["1.2.."], %{1 => :a, 2 => :b})
    %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => way([@east, @east], [1, 0])})
    assert actions(trace, 1) == ~w(move move idle idle idle idle idle idle)
    assert cone(after_turn, 1) == nil
  end

  test "nobody ever shares a tile, whatever the plans" do
    :rand.seed(:exsss, 11)
    people = %{1 => :a, 2 => :a, 3 => :a, 4 => :b, 5 => :b, 6 => :b}
    state = start(["123", "...", "456"], people)
    directions = for dx <- -1..1, dy <- -1..1, {dx, dy} != {0, 0}, do: [dx, dy]

    Enum.reduce(1..600, state, fn _, state ->
      plans = Map.new(people, fn {id, _} -> {id, way(for _ <- 1..3, do: Enum.random(directions))} end)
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
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, [2, 0])})
      assert [[0, 0], [1, 0], [2, 0] | _] = tiles(trace, 1)
      assert hd(trace).moves[1] == %{path: [], opened: {1, 0}, stopped: false}
      assert ["open", "move", "move", "arm" | _] = actions(trace, 1)
      assert MapSet.member?(play(state).open, {1, 0})
    end

    test "opening one turns the character to it" do
      state = start(["1..", "+##", "...", "###", "2.."], @people)
      assert hd(Sim.resolve(state, %{1 => plan!(state, 1, [0, 2])}).trace).characters[1].facing == {0, 1}
    end

    test "one that somebody else has opened meanwhile takes no step" do
      state = start(["1..+...", "#######", "2......"], @people)
      assert preview!(state, 1, [5, 0]).move.steps == 6
      plans = %{1 => plan!(state, 1, [5, 0], [6, 0])}
      # It opened out of sight.
      %{trace: trace} = Sim.resolve(%{state | open: MapSet.new([{3, 0}])}, plans)
      assert actions(trace, 1) == ~w(move move move move move arm armed armed)
    end

    test "two can open the same one at once, and then meet in it" do
      state = start(["1+2"], @people)
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => way([@east]), 2 => way([@west])})
      assert [%{1 => "open", 2 => "open"}, %{1 => "move", 2 => "move"} | _] = Enum.map(trace, & &1.actions)
      assert MapSet.member?(state.open, {1, 0})
      assert {tile(state, 1), tile(state, 2)} == {[0, 0], [2, 0]}
    end
  end
end
