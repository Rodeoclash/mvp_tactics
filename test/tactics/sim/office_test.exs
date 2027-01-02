defmodule Tactics.Sim.OfficeTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder

  # A map that has anybody start off the floor, or a patrol that cannot walk its route, does not
  # load at all.
  test "is as large as it should be, and all of it can be walked to" do
    board = office01()
    assert {board.width, board.height} == {36, 24}
    assert {length(board.starts.a), length(board.starts.b), length(board.posts)} == {4, 4, 8}
    assert board.panes != []

    places = Enum.map(board.starts.a ++ board.starts.b ++ board.posts, & &1.tile)
    for tile <- places, do: assert(Board.standable?(board, MapSet.new(), tile))

    for y <- 0..23, x <- 0..35, Board.walkable?(board, MapSet.new(), {x, y}) do
      assert {:ok, _} = Pathfinder.path(board, MapSet.new(), MapSet.new(), {2, 11}, {x, y})
    end
  end

  test "has at least two ways between the squads that share no door" do
    board = office01()
    [from, to] = for side <- [:a, :b], do: hd(board.starts[side]).tile
    {:ok, first} = Pathfinder.path(board, MapSet.new(), MapSet.new(), from, to)
    doors = MapSet.new(Enum.filter(first, &(&1 in board.doors)))
    assert MapSet.size(doors) > 0
    assert {:ok, second} = Pathfinder.path(board, MapSet.new(), doors, from, to)
    assert MapSet.disjoint?(MapSet.new(second), doors)
  end

  test "nobody is in sight when a match starts" do
    {:ok, state} = Sim.new(constants(), office01(), 1, full_roster())
    assert for({_, %{seen: [_ | _]} = known} <- state.knowledge, do: known) == []
  end

  test "has shorter lines of sight than yard01" do
    [office, yard] =
      for board <- [office01(), yard01()] do
        doors = MapSet.new(board.doors)
        tiles = for y <- 0..23, x <- 0..35, Board.standable?(board, doors, {x, y}), do: {x, y}
        seen = for from <- tiles, do: Enum.count(tiles, &Board.sees?(board, doors, from, &1, 18))
        Enum.sum(seen) / length(tiles)
      end

    assert office < 0.75 * yard
  end
end
