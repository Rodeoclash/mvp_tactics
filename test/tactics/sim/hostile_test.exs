defmodule Tactics.Sim.HostileTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board

  # Plays turns in which hostile 2 follows its rules, and the players the given drafts: a tile
  # to move to, `{move, aim}`, or nil, for player 1, or a map of those by player. Returns what
  # the hostile planned, and where it was after each turn.
  defp play_turns(state, turns) do
    {played, _} =
      Enum.map_reduce(turns, {state, nil}, fn drafts, {state, memory} ->
        {plan, memory} = Sim.hostile_plan(state, 2, memory)
        state = play(state, drafts |> players_plans(state) |> Map.put(2, plan))
        {{summary(plan), tile(state, 2)}, {state, memory}}
      end)

    played
  end

  defp players_plans(drafts, state) do
    for {id, draft} <- if(is_map(drafts), do: drafts, else: %{1 => drafts}), into: %{} do
      {move, aim} = if is_tuple(draft), do: draft, else: {draft, nil}
      # Without an aim here they do not aim ahead, so that nobody shoots whom the test is not about.
      {id, Map.put(plan!(state, id, move, aim), "aim", aim)}
    end
  end

  # How many tiles it walks, and what it aims at.
  defp summary(%{"move" => [], "aim" => nil}), do: :keep
  defp summary(%{"move" => move, "aim" => aim}), do: {length(move), aim}

  # Nobody dies in these.
  @tough [constants: [health: 100_000]]

  describe "a sentry" do
    test "watches the way its post faces, then where it saw somebody, and turns back" do
      rows = ["2.......", "......#.", "......#1"]
      state = start(rows, %{1 => :a, 2 => {:sentry, facing: [0, 1]}}, @tough)

      assert play_turns(state, [nil, [7, 0], [7, 2], nil, nil, nil, nil]) == [
               {{0, [0, 1]}, [0, 0]},
               {:keep, [0, 0]},
               {{0, [7, 0]}, [0, 0]},
               {:keep, [0, 0]},
               {:keep, [0, 0]},
               {{0, [0, 1]}, [0, 0]},
               {:keep, [0, 0]}
             ]
    end

    test "keeps its cone on somebody who stays in it, and turns it after somebody who leaves it" do
      state = start(["2......1", "........", "........", "........"], %{1 => :a, 2 => :sentry}, @tough)

      assert [{{0, [7, 0]}, _}, {:keep, _}, {{0, [5, 3]}, _}] = play_turns(state, [[5, 0], [5, 3], nil])
    end

    test "aims as far as its gun goes at somebody beyond that" do
      state = start(["2................1"], %{1 => :a, 2 => :sentry}, @tough)
      assert [{{0, [16, 0]}, _}] = play_turns(state, [nil])
    end
  end

  describe "a patrol" do
    test "walks its route and aims ahead, falls back from somebody it saw, and walks on" do
      rows = ["2..........", "#####.#####", ".1........."]
      state = start(rows, %{1 => :a, 2 => {:patrol, route: [[0, 0], [10, 0]]}}, @tough)

      assert play_turns(state, [nil, nil, [7, 2], nil, nil, nil]) == [
               {{5, [6, 0]}, [5, 0]},
               # There, it aims the way that it is going to take.
               {{5, [9, 0]}, [10, 0]},
               {{5, [4, 0]}, [5, 0]},
               # A step aside from the gap through which it saw 1, and it aims into the gap.
               {{1, [5, 1]}, [6, 0]},
               {:keep, [6, 0]},
               {{5, [0, 0]}, [1, 0]}
             ]
    end

    # 2 comes from the north and sees 1 at the far end of the long row.
    @corner [
      "###.######",
      "###.######",
      "2........1",
      "###.#####."
    ]

    test "falls back to where the enemy cannot see it, aims at the corner, and holds" do
      state = start(@corner, %{1 => :a, 2 => {:patrol, route: [[4, 2], [0, 2]]}}, @tough)
      assert [{{moved, corner}, hold}, {:keep, hold}] = play_turns(state, [nil, nil])
      assert moved > 0
      refute sees?(state, hold, [9, 2])
      assert sees?(state, corner, [9, 2])
      assert sees?(state, hold, corner)
    end

    test "stays at its corner while the enemy is in its cone, and when it only hears a shot" do
      state = start(@corner, %{1 => :a, 2 => {:patrol, route: [[4, 2], [0, 2]]}}, @tough)
      # 1 goes on shooting at 3, whom only 1 sees.
      shoots = [nil, {nil, [9, 4]}, nil, nil, nil]
      people = %{1 => :a, 2 => {:patrol, route: [[4, 2], [0, 2]]}, 3 => :b}

      for {loud, moves_on?} <- [{20, false}, {0, true}] do
        opts = [constants: [health: 100_000, guns: guns(%{"loud" => loud})]]
        [_ | later] = (@corner ++ ["#########3"]) |> start(people, opts) |> play_turns(shoots)
        assert {loud, Enum.any?(later, fn {plan, _} -> plan != :keep end)} == {loud, moves_on?}
      end

      # 1 comes round the corner into the cone.
      assert [{{_, [4, 2]}, hold}, {:keep, hold}, {:keep, hold}] = play_turns(state, [nil, [4, 2], nil])
    end

    test "stands and aims at somebody it cannot hide from" do
      state = start(["2.......1"], %{1 => :a, 2 => {:patrol, route: [[4, 0], [0, 0]]}}, @tough)
      assert [{{0, [8, 0]}, [0, 0]}, {:keep, _}] = play_turns(state, [nil, nil])
    end

    @square [[0, 0], [2, 0], [2, 1], [0, 1]]

    test "goes for one waypoint a turn" do
      state = start(["2...", "....", "####", "1..."], %{1 => :a, 2 => {:patrol, route: @square}}, @tough)

      assert play_turns(state, [nil, nil, nil, nil]) == [
               {{2, [2, 1]}, [2, 0]},
               {{1, [1, 1]}, [2, 1]},
               {{2, [0, 0]}, [0, 1]},
               {{1, [1, 0]}, [0, 0]}
             ]
    end

    test "passes over a waypoint on which it sees somebody stand" do
      people = %{1 => :a, 2 => {:patrol, route: @square}, 3 => :sentry}
      state = start(["2.3.", "....", "####", "1..."], people, @tough)
      assert [{{2, [1, 1]}, [2, 1]}, {{2, [0, 0]}, [0, 1]}] = play_turns(state, [nil, nil])
    end
  end

  defp sees?(state, from, to), do: Board.sees?(state.board, state.doors, List.to_tuple(from), List.to_tuple(to), 18)

  describe "a hunter" do
    test "comes round out of sight of where it saw somebody, and runs straight if it cannot" do
      hidden = ["2..........1", ".#########..", "............"]
      # The same with the way round closed at its end.
      closed = ["2..........1", ".#########..", ".........#.."]

      state = start(closed, %{1 => :a, 2 => :hunter}, @tough)
      assert [{{6, [11, 0]}, [6, 0]}, {:keep, [6, 0]}] = play_turns(state, [nil, nil])

      state = start(hidden, %{1 => :a, 2 => :hunter}, @tough)
      {plan, _} = Sim.hostile_plan(state, 2, nil)
      for step <- Sim.resolve(state, %{2 => plan}).trace, do: refute(sees?(state, tile(step, 2), [11, 0]))

      # It comes out a tile short of 1, or as soon as its gun reaches.
      assert [{{6, _}, [5, 2]}, {{_, [11, 0]}, near}] = play_turns(state, [nil, nil])
      assert Board.within?(List.to_tuple(near), {11, 0}, 2)
    end

    test "stands until it sees somebody, runs up to there, looks, and goes back" do
      rows = ["2.........", "#########.", ".........1"]
      state = start(rows, %{1 => :a, 2 => :hunter}, @tough)

      assert play_turns(state, [nil, [9, 0], [5, 2], nil, nil, nil, nil, nil]) == [
               {{0, [0, 1]}, [0, 0]},
               {:keep, [0, 0]},
               {{6, [9, 0]}, [6, 0]},
               {{2, [9, 0]}, [8, 0]},
               {:keep, [8, 0]},
               {{6, [1, 0]}, [2, 0]},
               {{2, [0, 1]}, [0, 0]},
               {:keep, [0, 0]}
             ]
    end

    test "stands and aims once somebody is in range of its gun" do
      state = start(["2...........1"], %{1 => :a, 2 => :hunter}, @tough)

      assert play_turns(state, [nil, nil, [11, 0]]) == [
               {{6, [12, 0]}, [6, 0]},
               {:keep, [6, 0]},
               {:keep, [6, 0]}
             ]
    end

    test "stands and aims at somebody it cannot get to" do
      state = start(["2......o..1"], %{1 => :a, 2 => :hunter}, @tough)
      assert [{{0, [6, 0]}, [0, 0]}] = play_turns(state, [nil])
    end
  end

  describe "a shot that is heard" do
    defp loud(loud) do
      [constants: certain(health: 100_000, guns: guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => loud}))]
    end

    test "turns a hostile of any kind to where it came from, if it is loud enough" do
      # 4.47 tiles away.
      rows = ["2.......", "########", "....1..3"]

      for kind <- [:sentry, :patrol, :hunter], {loud, after_it} <- [{5, {0, [4, 2]}}, {4, :keep}] do
        state = start(rows, %{1 => :a, 2 => kind, 3 => :b}, loud(loud))
        assert [{{0, [0, 1]}, _}, {plan, [0, 0]}] = play_turns(state, [{nil, [7, 2]}, nil])
        assert {kind, loud, plan} == {kind, loud, after_it}
      end
    end

    test "is forgotten like an enemy that was seen" do
      state = start(["2.......", "########", "....1..3"], %{1 => :a, 2 => :sentry, 3 => :b}, loud(5))

      # 1 walks away after the first turn.
      assert [_, {{0, [4, 2]}, _}, {:keep, _}, {{0, [0, 1]}, _}] =
               play_turns(state, [{nil, [7, 2]}, [3, 2], nil, nil])
    end

    test "brings a hunter, and stops a patrol on its route" do
      rows = ["2.........", "#########.", "..1...3..."]
      shoots = [{nil, [6, 2]}, {nil, [6, 2]}]
      state = start(rows, %{1 => :a, 2 => :hunter, 3 => :b}, loud(10))
      assert [{{0, [0, 1]}, [0, 0]}, {{6, _}, [6, 0]}] = play_turns(state, shoots)

      state = start(rows, %{1 => :a, 2 => {:patrol, route: [[2, 0], [0, 0]]}, 3 => :b}, loud(10))
      assert [{{2, _}, [2, 0]}, {{0, [2, 2]}, [2, 0]}] = play_turns(state, shoots)
    end

    test "does not count beside somebody it saw, or from a hostile that it sees" do
      # 1 shoots behind the wall, and 3 stands in the open.
      state = start(["2......3", "########", "1...4..."], %{1 => :a, 2 => :sentry, 3 => :a, 4 => :b}, loud(20))
      assert [{{0, [7, 0]}, _}, {:keep, _}] = play_turns(state, [%{1 => {nil, [4, 2]}}, %{}])

      # 3 shoots at 1, whom 2 does not see.
      for {row, after_it} <- [{"2..3", :keep}, {"2#.3", {0, [3, 0]}}] do
        state = start([row, "###.", "###.", "###1"], %{1 => :a, 2 => :sentry, 3 => {:sentry, facing: [0, 1]}}, loud(20))
        assert [{{0, [0, 1]}, _}, {plan, _}] = play_turns(state, [%{3 => {nil, [3, 1]}}, %{}])
        assert {row, plan} == {row, after_it}
      end
    end

    test "turns whoever it hurts to where it came from, and not blindly round" do
      rows = ["....1...", "........", "........", "2.......", "........"]
      opts = Keyword.update!(loud(20), :constants, &Keyword.put(&1, :sight_arc_deg, 180))
      state = start(rows, %{1 => :a, 2 => {:sentry, facing: [0, 1]}}, opts)
      assert [_, {{0, [4, 0]}, _}] = play_turns(state, [{nil, [0, 3]}, nil])
    end
  end

  describe "with an arc of 180 degrees" do
    @arc [constants: [health: 100_000, sight_arc_deg: 180]]

    test "a sentry does not react to who stands behind it, until that one comes in front" do
      state = start(["1..2....", "........"], %{1 => :a, 2 => {:sentry, facing: [1, 0]}}, @arc)

      assert [{{0, [4, 0]}, _}, {:keep, _}, {:keep, _}, {{0, [4, 1]}, _}] =
               play_turns(state, [[2, 0], nil, [4, 1], nil])
    end

    test "a patrol does not notice who follows it, until it turns round" do
      # It is in the cone by then that the patrol aims back along its route.
      people = %{1 => :a, 2 => {:patrol, facing: [1, 0], route: [[1, 0], [11, 0]]}}
      state = start(["12.........."], people, @arc)

      assert [{{5, [7, 0]}, [6, 0]}, {{5, [10, 0]}, [11, 0]}, {:keep, [11, 0]}] =
               play_turns(state, [[5, 0], nil, nil])
    end

    test "a hunter does not react to who stands behind it, until that one comes in front" do
      state = start(["1.2.....", "........"], %{1 => :a, 2 => {:hunter, facing: [1, 0]}}, @arc)
      assert [{{0, [3, 0]}, _}, {:keep, _}, {:keep, _}] = play_turns(state, [[1, 0], nil, nil])

      # In front it is in the wide cone of its shotgun already.
      assert [{{0, [3, 0]}, _}, {:keep, _}, {{0, [2, 1]}, _}] = play_turns(state, [[1, 0], [2, 1], nil])
    end
  end

  describe "a hostile that is hurt" do
    # By shots that it does not hear.
    @silent guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => 0})
    @hurt [constants: certain(health: 100_000, sight_arc_deg: 180, guns: @silent)]

    test "from behind turns right round, and keeps its cone on the attacker it then sees" do
      for {kind, before} <- [sentry: {0, [4, 0]}, hunter: {0, [4, 0]}] do
        state = start(["1..2...."], %{1 => :a, 2 => {kind, facing: [1, 0]}}, @hurt)

        assert [{^before, _}, {{0, [2, 0]}, [3, 0]}, {:keep, [3, 0]}] = play_turns(state, [{nil, [3, 0]}, nil, nil])
      end
    end

    test "turns a quarter on when it is hurt again and sees nobody" do
      # 1 shoots from the west and hides. Then 3 comes out in the east.
      people = %{1 => :a, 2 => {:sentry, facing: [1, 0]}, 3 => :a}
      state = start(["########", "1..2....", ".######3"], people, @hurt)
      ambush = %{1 => [0, 2], 3 => {[7, 1], [3, 1]}}

      assert [{{0, [4, 1]}, _}, {{0, [2, 1]}, _}, {{0, [3, 0]}, _}, {{0, [7, 1]}, _}] =
               play_turns(state, [{nil, [3, 1]}, ambush, %{}, %{}])
    end

    test "and then left alone faces as its post does again" do
      for kind <- [:sentry, :hunter] do
        state = start(["1..2....", ".#######"], %{1 => :a, 2 => {kind, facing: [1, 0]}}, @hurt)

        assert [{{0, [4, 0]}, _}, {{0, [2, 0]}, _}, {:keep, _}, {{0, [4, 0]}, _}, {:keep, _}] =
                 play_turns(state, [{nil, [3, 0]}, [0, 1], nil, nil, nil])
      end
    end

    test "by somebody it saw does not turn round" do
      state = start(["..2....1"], %{1 => :a, 2 => {:sentry, facing: [1, 0]}}, @hurt)
      assert [{{0, [7, 0]}, _}, {:keep, _}] = play_turns(state, [{nil, [2, 0]}, nil])
    end

    test "turns if whoever it saw was gone with the first step" do
      people = %{1 => :a, 2 => {:sentry, facing: [1, 0]}, 3 => :a}
      state = start(["1..2...3", "#######."], people, @hurt)
      assert [{{0, [7, 0]}, _}, {{0, [2, 0]}, _}] = play_turns(state, [%{1 => {nil, [3, 0]}, 3 => [7, 1]}, %{}])
    end

    test "turns as far round as it can at the edge of the map" do
      state = start(["1..2...."], %{1 => :a, 2 => {:sentry, facing: [1, 1]}}, @hurt)
      assert [_, {{0, [2, 0]}, _}] = play_turns(state, [{nil, [3, 0]}, nil])
    end

    test "turns round on patrol, and walks on if it sees nobody" do
      people = %{1 => :a, 2 => {:patrol, facing: [1, 0], route: [[1, 0], [11, 0]]}}
      state = start(["12..........", ".###########"], people, @hurt)

      assert play_turns(state, [{nil, [1, 0]}, [0, 1], nil, nil]) == [
               {{5, [7, 0]}, [6, 0]},
               {{0, [5, 0]}, [6, 0]},
               {:keep, [6, 0]},
               {{5, [10, 0]}, [11, 0]}
             ]
    end

    test "turns round as a hunter, and goes for its attacker" do
      state = start(["1........2...."], %{1 => :a, 2 => {:hunter, facing: [1, 0]}}, @hurt)

      assert [{{0, [10, 0]}, [9, 0]}, {{0, [8, 0]}, [9, 0]}, {{6, [0, 0]}, [3, 0]}, {:keep, [3, 0]}] =
               play_turns(state, [{nil, [9, 0]}, nil, nil, nil])
    end
  end
end
