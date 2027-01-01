defmodule Tactics.Sim.FacingTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Rules

  @half [sight_arc_deg: 180]

  # In degrees, from 0 to 180. Nowhere near exact, but no tile comes close to an edge of an
  # arc without being on it.
  defp angle({x1, y1}, {x2, y2}) do
    turned = abs(:math.atan2(y1, x1) - :math.atan2(y2, x2)) * 180 / :math.pi()
    min(turned, 360 - turned)
  end

  defp offsets, do: for(x <- -18..18, y <- -18..18, {x, y} != {0, 0}, do: {x, y})

  describe "the arc" do
    test "has the tiles up to half of its width to either side, for every width and direction" do
      for arc <- [90, 180, 270, 360], facing <- Board.directions() do
        wrong =
          Enum.reject(offsets(), fn {x, y} = offset ->
            Board.in_arc?(facing, arc, {5, 7}, {5 + x, 7 + y}) == angle(facing, offset) <= arc / 2 + 1.0e-6
          end)

        assert {arc, facing, wrong} == {arc, facing, []}
        assert Board.in_arc?(facing, arc, {5, 7}, {5, 7})
      end
    end

    test "of 360 degrees is sight all round, whichever way one faces" do
      board = yard01()
      {:ok, constants} = Rules.constants(constants(sight_arc_deg: 360))

      for from <- [{2, 11}, {12, 8}, {17, 9}, {20, 20}], facing <- Board.directions() do
        all_round = for to <- Board.around(board, from, 18), Board.sees?(board, MapSet.new(), from, to, 18), do: to
        assert Rules.tiles_in_sight(constants, board, MapSet.new(), %{tile: from, facing: facing}) == all_round
      end
    end

    test "limits what a squad sees to what is in front and level" do
      state = start([".....", "..1..", "....."], %{1 => :a}, constants: @half, facing: %{1 => [0, -1]})
      visible = MapSet.new(Sim.view(state, :a).visible)
      assert MapSet.subset?(MapSet.new(for x <- 0..4, y <- 0..1, do: [x, y]), visible)
      assert MapSet.disjoint?(MapSet.new(for x <- 0..4, do: [x, 2]), visible)
    end

    test "clips no cone, because whoever aims faces the target" do
      tiles = fn arc ->
        state =
          start(List.replace_at(List.duplicate(".......", 7), 3, "...1..."), %{1 => :a}, constants: [sight_arc_deg: arc])

        for x <- 0..6, y <- 0..6, [x, y] != [3, 3], do: preview!(state, 1, nil, [x, y]).cone.tiles
      end

      assert tiles.(180) == tiles.(360)
    end
  end

  test "the direction to a tile is the nearest of the 8" do
    for {x, y} = offset <- offsets() do
      nearest = Enum.min_by(Board.directions(), &angle(&1, offset))
      assert {offset, Board.direction({3, 4}, {3 + x, 4 + y})} == {offset, nearest}
    end
  end

  test "being shot at turns nobody" do
    state = start(["1...2"], %{1 => :a, 2 => :b}, constants: certain(@half))
    state = play(state, %{1 => plan!(state, 1, nil, [4, 0])})
    assert health(state, 2) < 100
    assert facing(state, 2) == [1, 0]
  end
end
