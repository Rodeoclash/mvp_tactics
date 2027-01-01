defmodule Tactics.Sim.FacingTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Rules

  @people %{1 => :a, 2 => :b}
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
  end

  test "the direction to a tile is the nearest of the 8" do
    for {x, y} = offset <- offsets() do
      nearest = Enum.min_by(Board.directions(), &angle(&1, offset))
      assert {offset, Board.direction({3, 4}, {3 + x, 4 + y})} == {offset, nearest}
    end
  end

  describe "turning" do
    test "comes free with a move, a sprint, and the opening of a door" do
      state = start(["1..+..", "......", "######", "2....."], @people, constants: @half)

      for direction <- [[1, 0], [1, 1], [0, 1]] do
        %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => steps([["move", direction]])})
        assert facing(after_turn, 1) == direction
        assert hd(trace).characters[1].points == 7
      end

      state = play(state)
      state = play(state, %{1 => steps([["sprint", [[0, 1], [1, 0]]], ["sprint", [[1, 0], [0, -1]]]])})
      assert {tile(state, 1), facing(state, 1)} == {[2, 0], [0, -1]}
      state = play(state, %{1 => steps([["open", [1, 0]]])})
      assert {tile(state, 1), facing(state, 1)} == {[2, 0], [1, 0]}
    end

    test "does not come with a step that did not work" do
      state = start(["1..", "#..", "###", "2.."], @people, constants: @half)
      # Into the edge of the map, then one that works, then into a wall.
      plan = steps([["move", [-1, 0]], ["move", [1, 0]], ["move", [0, -1]]])
      trace = Sim.resolve(state, %{1 => plan}).trace
      assert trace |> Enum.take(3) |> Enum.map(& &1.characters[1].facing) == [{1, 0}, {1, 0}, {1, 0}]

      # The first half of a sprint counts if the second is stopped.
      state = state |> play() |> play(%{1 => steps([["sprint", [[1, 0], [0, -1]]]])})
      assert {tile(state, 1), facing(state, 1)} == {[1, 0], [1, 0]}
    end

    test "on the spot takes a step and its points, and goes any way at once" do
      state = start(["1....", "#####", "2...."], @people, constants: [sight_arc_deg: 180, face_points: 2])
      orders = [["go", [2, 0]], ["face", [0, 0]], ["wait"]]
      preview = preview!(state, 1, orders)
      assert %{start: %{facing: [1, 0]}, end: %{tile: [2, 0], facing: [-1, 0]}, banks: 4} = preview

      assert %{action: "face", target: [0, 0], width: nil, path: [], points: 4, facing: [-1, 0], order: 1} =
               Enum.at(preview.steps, 2)

      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, orders)})
      assert facing(after_turn, 1) == [-1, 0]
      assert Enum.at(trace, 2).characters[1].points == 4

      assert Sim.plan(state, 1, draft([["face", [0, 0]]])) == {:error, :own_tile}
      assert Sim.plan(state, 1, draft([["face", [99, 0]]])) == {:error, :outside_map}
      assert Sim.plan(state, 1, draft(List.duplicate(["face", [4, 0]], 5))) == {:error, :not_enough_points}
    end

    test "on the spot looks at the tile from where the character really is" do
      # 1 is stopped by 3, and looks at [0, 2] from [1, 0] instead of from [0, 1].
      people = %{1 => :a, 3 => :b}
      state = start([".1.", "3..", "..."], people, constants: @half, facing: %{1 => [1, 0], 3 => [1, 0]})
      plans = %{1 => plan!(state, 1, [["go", [0, 1]], ["face", [0, 2]]]), 3 => steps([["wait"]])}
      assert List.last(preview!(state, 1, [["go", [0, 1]], ["face", [0, 2]]]).steps).facing == [0, 1]
      after_turn = play(state, plans)
      assert {tile(after_turn, 1), facing(after_turn, 1)} == {[1, 0], [-1, 1]}
    end

    test "is done by nothing else" do
      state = start(["..1..", "....2"], @people, constants: @half)
      orders = [["shot", [2, 1]], ["overwatch", [2, 1], "narrow"], ["wait"]]
      state = play(state, %{1 => plan!(state, 1, orders), 2 => steps([["shot", [4, 0]]])})
      assert facing(state, 1) == [1, 0]
    end
  end

  describe "cones and shots" do
    test "are refused outside the arc faced at that step of the plan" do
      state = start(["..1..", "#####", "2...."], @people, constants: @half)

      for order <- [["shot", [0, 0]], ["overwatch", [0, 0], "narrow"]] do
        assert Sim.plan(state, 1, draft([order])) == {:error, :out_of_arc}
        assert {:ok, _} = Sim.plan(state, 1, draft([["face", [0, 0]], order]))
        assert {:ok, _} = Sim.plan(state, 1, draft([["go", [1, 0]], order]))
        assert Sim.plan(state, 1, draft([["go", [3, 0]], order])) == {:error, :out_of_arc}
      end
    end

    test "come to nothing if the character was stopped and faces another way" do
      # 3 is behind 1, which wants to go there and shoot at 2. It is stopped, and goes on facing east.
      people = %{1 => :a, 2 => :b, 3 => :b}
      state = start(["2..31..."], people, constants: certain(@half))

      for order <- [["shot", [0, 0]], ["overwatch", [0, 0], "medium"]] do
        orders = [["go", [3, 0]], order]
        assert Enum.at(preview!(state, 1, orders).steps, 1).facing == [-1, 0]

        %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, orders)})
        assert {tile(after_turn, 1), facing(after_turn, 1)} == {[4, 0], [1, 0]}
        assert {health(after_turn, 2), health(after_turn, 3)} == {100, 100}
        assert after_turn.characters[1].cone == nil
        assert Enum.at(trace, 1).characters[1].points == 6
      end
    end

    test "the arc clips a cone to what its owner sees" do
      rows = List.duplicate(".......", 7)
      rows = List.replace_at(rows, 3, "...1...")

      tiles = fn arc ->
        state = start(rows, %{1 => :a}, constants: [sight_arc_deg: arc])
        # Along the edge of the arc of 180 degrees.
        [cone] = preview!(state, 1, [["overwatch", [3, 0], "wide"]]).cones
        MapSet.new(cone.tiles)
      end

      assert MapSet.subset?(MapSet.new([[2, 1], [3, 1], [4, 1]]), tiles.(360))
      assert tiles.(180) == MapSet.filter(tiles.(360), fn [x, _] -> x >= 3 end)
    end

    test "the chances are those of tiles that can be shot at" do
      state = start(["..1..", "#####", "2...."], @people, constants: @half)
      assert Enum.map(preview!(state, 1, []).end.chances, &Enum.take(&1, 2)) == [[3, 0], [4, 0]]
      assert Enum.map(preview!(state, 1, [["face", [0, 0]]]).end.chances, &Enum.take(&1, 2)) == [[0, 0], [1, 0]]
    end
  end
end
