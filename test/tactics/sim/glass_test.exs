defmodule Tactics.Sim.GlassTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Knowledge

  @people %{1 => :a, 2 => :b}

  defp broken(view), do: for(%{tile: tile, broken: true} <- view.glass, do: tile)

  describe "a shot at somebody behind glass" do
    setup do
      %{state: start(["1..=..2"], @people, constants: certain(health: 1000))}
    end

    test "breaks the pane and hurts nobody, and the next one passes", %{state: state} do
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, nil, [6, 0])})
      # An SMG is armed in step 2, and fires in every step.
      assert [_, %{shots: [broke]}, %{shots: [passed]} | _] = trace
      assert %{to: {3, 0}, target: nil, hit: false, broke: {3, 0}} = broke
      assert %{to: {6, 0}, target: 2, hit: true, broke: nil} = passed
      assert trace |> Enum.take(3) |> Enum.map(& &1.characters[2].health) == [1000, 1000, 975]

      for side <- [:a, :b] do
        assert [first, second | _] = Sim.trace_view(state, trace, side)
        assert {broken(first), broken(second)} == {[], [[3, 0]]}
        assert [%{to: [3, 0], target: nil, hit: false, broke: [3, 0]}] = second.shots
        assert broken(Sim.view(after_turn, side)) == [[3, 0]]
      end
    end

    test "rolls nothing, so the generator stays where it is", %{state: state} do
      short = start(["1..=..2"], @people, constants: [steps_per_turn: 2])
      after_turn = play(short, %{1 => plan!(short, 1, nil, [6, 0])})
      assert after_turn.random == state.random
      assert Sim.hash(after_turn) != Sim.hash(%{after_turn | open: MapSet.new()})
    end

    test "has no chance to hit in the preview until the pane is broken", %{state: state} do
      assert [[1, 0, 100], [2, 0, 100], [4, 0, 0], [5, 0, 0], [6, 0, 0]] =
               preview!(state, 1, nil, [6, 0]).end.chances

      state = play(state, %{1 => plan!(state, 1, nil, [6, 0])})
      assert [3, 0, 100] in preview!(state, 1, nil).end.chances
      assert [6, 0, 100] in preview!(state, 1, nil).end.chances
    end

    test "breaks one pane at a time, the nearest first" do
      state = start(["1.=.=.2"], @people, constants: certain(health: 1000))
      trace = Sim.resolve(state, %{1 => plan!(state, 1, nil, [6, 0])}).trace

      assert trace |> Enum.map(fn step -> Enum.map(step.shots, & &1.broke) end) |> Enum.take(4) == [
               [],
               [{2, 0}],
               [{4, 0}],
               [nil]
             ]
    end

    test "is stopped once by each pane when two fire in the same step" do
      state = start(["1..=..2", "3......"], Map.put(@people, 3, :a), constants: certain(health: 1000))
      plans = %{1 => plan!(state, 1, nil, [6, 0]), 2 => plan!(state, 2, nil, [0, 0])}
      assert [_, second, third | _] = Sim.resolve(state, plans).trace
      assert Enum.map(second.shots, & &1.broke) == [{3, 0}, {3, 0}]
      assert Enum.map(third.shots, & &1.target) == [2, 1]
    end
  end

  # Along every line of sight of the office, from both ends, whatever is broken already.
  test "a shot that glass stops breaks a whole pane, and gets through once it has broken them all" do
    board = office01()
    doors = MapSet.new(board.doors)
    tiles = for y <- 0..(board.height - 1), x <- 0..(board.width - 1), Board.standable?(board, doors, {x, y}), do: {x, y}

    shots =
      for from <- tiles,
          to <- tiles,
          Board.sees?(board, doors, from, to, 10),
          pane = Board.pane(board, doors, from, to) do
        assert Board.pane(board, doors, to, from)
        assert panes_broken(board, doors, from, to, pane) > 0
      end

    assert length(shots) > 100
  end

  defp panes_broken(_board, _open, _from, _to, nil), do: 0

  defp panes_broken(board, open, from, to, pane) do
    assert pane in board.panes and not MapSet.member?(open, pane)
    open = MapSet.put(open, pane)
    1 + panes_broken(board, open, from, to, Board.pane(board, open, from, to))
  end

  test "a whole pane stops who walks, and a broken one does not" do
    state = start(["1..=..2"], @people, constants: certain(health: 1000))
    assert Sim.plan(state, 1, draft([5, 0])) == {:error, :no_path}
    assert Sim.plan(state, 1, draft([3, 0])) == {:error, :not_walkable}
    assert state |> play(%{1 => way(List.duplicate([1, 0], 5))}) |> tile(1) == [2, 0]

    state = play(state, %{1 => plan!(state, 1, nil, [6, 0])})
    assert preview!(state, 1, [5, 0]).move.path == [[1, 0], [2, 0], [3, 0], [4, 0], [5, 0]]
    assert state |> play(%{1 => plan!(state, 1, [5, 0])}) |> tile(1) == [5, 0]
    assert state |> play(%{1 => plan!(state, 1, [3, 0])}) |> tile(1) == [3, 0]
  end

  describe "a pane that breaks out of sight" do
    # 3 and the hostile 4 are behind a wall with a door, and see nothing of the lane of 1 and 2.
    @rows ["1..=..2", "#####+#", "3....4."]
    @four %{1 => :a, 2 => :b, 4 => {:hunter, facing: [-1, 0]}}

    test "is whole for a hostile, until it sees it" do
      state = start(@rows, @four, constants: certain(health: 1000))
      state = play(state, %{1 => plan!(state, 1, nil, [6, 0])})
      assert MapSet.member?(state.open, {3, 0})
      assert Knowledge.percept(state, 4).open == MapSet.new()

      # 2 opens the door to it.
      state = play(state, %{2 => way([[-1, 0], [0, 1]])})
      assert MapSet.member?(Knowledge.percept(state, 4).open, {5, 1})
      refute MapSet.member?(Knowledge.percept(state, 4).open, {3, 0})
    end

    test "is whole for a squad in its view, previews, and refusals, until it sees it" do
      rows = ["1..=..#.2", "#####.#..", "4........"]
      people = %{1 => :hunter, 2 => :b, 4 => :a}
      state = start(rows, people, constants: certain(health: 1000, sight_range: 3))
      unseen = %{state | open: MapSet.new([{3, 0}])}

      for known <- [state, unseen] do
        assert broken(Sim.view(known, :a)) == []
        assert Sim.plan(known, 4, draft([3, 0])) == {:error, :not_walkable}
      end

      assert Sim.view(state, :a) == Sim.view(unseen, :a)
      assert Sim.bot_plans(state, :a, %{}, %{}) == Sim.bot_plans(unseen, :a, %{}, %{})

      # From (5, 1) it has the pane in sight.
      state = play(unseen, %{4 => way(List.duplicate([1, 0], 4) ++ [[1, -1]])})
      assert tile(state, 4) == [5, 1]
      assert broken(Sim.view(state, :a)) == [[3, 0]]
      assert broken(Sim.view(state, :b)) == []
      assert {:ok, _} = Sim.plan(state, 4, draft([3, 0]))
    end
  end
end
