defmodule Tactics.Sim.OfficeTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder

  # A map that has anybody start off the floor, or a patrol that cannot walk its route, does not
  # load at all.
  test "has starts for four squads of four, and all of it can be walked to" do
    board = office01()
    for side <- squads(), do: assert({side, length(board.starts[side])} == {side, 4})
    assert length(board.posts) == 8
    assert board.panes != []

    from = hd(board.starts[hd(squads())]).tile

    for y <- 0..(board.height - 1), x <- 0..(board.width - 1), Board.walkable?(board, MapSet.new(), {x, y}) do
      assert {:ok, _} = Pathfinder.path(board, MapSet.new(), MapSet.new(), from, {x, y})
    end
  end

  test "has at least two ways between any two squads that share no door" do
    board = office01()

    for one <- squads(), other <- squads(), one < other do
      [from, to] = for side <- [one, other], do: hd(board.starts[side]).tile
      {:ok, first} = Pathfinder.path(board, MapSet.new(), MapSet.new(), from, to)
      doors = MapSet.new(Enum.filter(first, &(&1 in board.doors)))
      assert {:ok, _} = Pathfinder.path(board, MapSet.new(), doors, from, to)
    end
  end

  test "nobody is in sight when a match starts" do
    {:ok, state} = Sim.new(constants(), office01(), 1, full_roster())
    assert for({_, %{seen: [_ | _]} = known} <- state.knowledge, do: known) == []
  end
end
