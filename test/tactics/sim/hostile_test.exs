defmodule Tactics.Sim.HostileTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim

  # Plays turns in which hostile 2 follows its rules, and player 1 the given orders.
  # Returns the plans of the hostile, and where it was after each turn.
  defp play_turns(state, turns) do
    {played, _} =
      Enum.map_reduce(turns, {state, nil}, fn orders, {state, memory} ->
        {plan, memory} = Sim.hostile_plan(state, 2, memory)
        state = play(state, %{1 => plan!(state, 1, orders), 2 => plan})
        {{summary(plan), tile(state, 2)}, {state, memory}}
      end)

    played
  end

  # What matters of a plan: the cone it holds or sets up, or else how it moves.
  defp summary(%{"hold" => true}), do: :hold

  defp summary(plan) do
    case Enum.reject(plan["steps"], &(&1 == ["wait"])) do
      [["overwatch", target, width, 1] | _] -> {width, target}
      steps -> Enum.map(steps, &hd/1)
    end
  end

  # Nobody dies in these.
  @tough [constants: [health: 10_000]]

  test "a sentry watches the way it faces, then where it saw somebody, and turns back" do
    rows = ["2......", "###.###", "1......"]
    state = start(rows, %{1 => :a, 2 => {:sentry, facing: [1, 0]}}, @tough)

    assert play_turns(state, [[], [["go", [3, 0]], ["go", [0, 2]]], [], [], [], []]) == [
             {{"medium", [1, 0]}, [0, 0]},
             {:hold, [0, 0]},
             {{"narrow", [3, 0]}, [0, 0]},
             {:hold, [0, 0]},
             {{"medium", [1, 0]}, [0, 0]},
             {:hold, [0, 0]}
           ]
  end

  test "a sentry turns its cone after somebody who stays in sight" do
    state = start(["2......1"], %{1 => :a, 2 => {:sentry, facing: [1, 0]}}, @tough)

    assert [{{"narrow", [7, 0]}, _}, {{"narrow", [5, 0]}, _}, {:hold, _}] =
             play_turns(state, [[["go", [5, 0]]], [], []])
  end

  test "a patrol walks its route, stops for somebody it saw, and walks on" do
    rows = ["2..........", "#####.#####", "1.........."]
    state = start(rows, %{1 => :a, 2 => {:patrol, route: [[0, 0], [10, 0]]}}, @tough)
    walk = List.duplicate("move", 5)

    assert play_turns(state, [[], [], [["go", [7, 2]]], [], [], []]) == [
             {walk, [5, 0]},
             {walk, [10, 0]},
             {walk, [5, 0]},
             {{"medium", [6, 2]}, [5, 0]},
             {:hold, [5, 0]},
             {walk, [0, 0]}
           ]
  end

  test "a patrol passes waypoints on the way without stopping" do
    state = start(["2...", "....", "###1"], %{1 => :b, 2 => {:patrol, route: [[0, 0], [2, 0], [2, 1], [0, 1]]}}, @tough)
    # Player 1 would be in sight, so look at the first plan of somebody who has seen nobody.
    state = put_in(state.knowledge[2], %{state.knowledge[2] | seen: [], sightings: %{}})
    {plan, _} = Sim.hostile_plan(state, 2, nil)
    assert state |> play(%{2 => plan}) |> tile(2) == [0, 1]
  end

  test "a hunter stands until it sees somebody, runs there, looks around, and goes back" do
    rows = ["2.........", "#########.", ".........1"]
    state = start(rows, %{1 => :a, 2 => :hunter}, @tough)
    out_and_away = [["go", [9, 0]], ["go", [5, 2]]]

    assert play_turns(state, [[], out_and_away, [], [], [], [], []]) == [
             {[], [0, 0]},
             {[], [0, 0]},
             {["sprint", "sprint", "sprint"], [6, 0]},
             {["sprint", "move"], [9, 0]},
             {List.duplicate("move", 6), [3, 0]},
             {List.duplicate("move", 3), [0, 0]},
             {[], [0, 0]}
           ]
  end

  test "a hunter with somebody near sets a narrow cone instead, and holds it" do
    state = start(["2...........1"], %{1 => :a, 2 => :hunter}, @tough)

    assert play_turns(state, [[], [], [], [["go", [11, 0]]], []]) == [
             {List.duplicate("move", 6), [6, 0]},
             {{"narrow", [12, 0]}, [6, 0]},
             {:hold, [6, 0]},
             {:hold, [6, 0]},
             {{"narrow", [11, 0]}, [6, 0]}
           ]
  end

  test "hostiles do not share what they see" do
    people = %{1 => :a, 2 => {:sentry, facing: [-1, 0]}, 3 => {:sentry, facing: [0, -1]}}
    state = start(["1...2", "###.#", "###.#", "###3#"], people, @tough)
    assert {%{"steps" => [["overwatch", [0, 0], "narrow", 1] | _]}, _} = Sim.hostile_plan(state, 2, nil)
    assert {%{"steps" => [["overwatch", [3, 2], "medium", 1] | _]}, _} = Sim.hostile_plan(state, 3, nil)
  end
end
