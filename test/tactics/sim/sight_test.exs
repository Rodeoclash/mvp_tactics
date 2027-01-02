defmodule Tactics.Sim.SightTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder

  describe "line of sight" do
    test "is the same from both ends, and for both squads, all over yard01" do
      board = yard01()
      tiles = for y <- 0..(board.height - 1), x <- 0..(board.width - 1), do: {x, y}
      doors = MapSet.new(board.doors)
      mirror = fn {x, y} -> {board.width - 1 - x, y} end

      wrong =
        for open <- [MapSet.new(), doors],
            one <- tiles,
            other <- tiles,
            one < other,
            Board.within?(one, other, 18),
            sees = Board.sees?(board, open, one, other, 18),
            Board.sees?(board, open, other, one, 18) != sees or
              Board.sees?(board, open, mirror.(one), mirror.(other), 18) != sees,
            do: {one, other}

      assert wrong == []
    end

    test "is ended by walls and closed doors, and not by low cover" do
      sees? = fn row, open -> Board.sees?(board([row]), MapSet.new(open), {0, 0}, {4, 0}, 18) end
      assert sees?.(".....", [])
      assert sees?.("..o..", [])
      refute sees?.("..#..", [])
      refute sees?.("..+..", [])
      assert sees?.("..+..", [{2, 0}])
    end

    test "does not pass diagonally between two walls" do
      refute Board.sees?(board([".#", "#."]), MapSet.new(), {0, 0}, {1, 1}, 18)
      assert Board.sees?(board([".#", ".."]), MapSet.new(), {0, 0}, {1, 1}, 18)
    end

    test "ends at the sight range" do
      board = board([String.duplicate(".", 30)])
      assert Board.sees?(board, MapSet.new(), {0, 0}, {18, 0}, 18)
      refute Board.sees?(board, MapSet.new(), {0, 0}, {19, 0}, 18)
    end
  end

  describe "yard01" do
    # Only C and D see some of the posts next to them, from behind.
    test "no squad and no hostile has another squad in sight when a match starts" do
      {:ok, state} = Sim.new(constants(), yard01(), 1, full_roster())
      for side <- squads(), do: assert(Enum.all?(Sim.view(state, side).enemies, &(&1.side == :hostile)))
      hostiles = for {id, %{seen: seen}} <- state.knowledge, is_integer(id), do: seen
      assert hostiles == List.duplicate([], 8)
    end

    test "is the same from both ends, and all of it can be walked to" do
      board = yard01()
      assert [rows] = board.layout.levels
      assert Enum.all?(rows, &(String.reverse(&1) == &1))

      mirrored = fn starts ->
        starts
        |> Enum.map(fn %{tile: {x, y}, facing: {dx, dy}} -> %{tile: {35 - x, y}, facing: {-dx, dy}} end)
        |> Enum.sort()
      end

      for {side, other} <- [a: :b, c: :c, d: :d],
          do: assert(mirrored.(board.starts[side]) == Enum.sort(board.starts[other]))

      for y <- 0..23, x <- 0..35, Board.walkable?(board, MapSet.new(), {x, y}) do
        assert {:ok, _} = Pathfinder.path(board, MapSet.new(), MapSet.new(), {2, 11}, {x, y})
      end
    end
  end
end
