defmodule Tactics.Sim.BotTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board

  @tough [constants: [health: 100_000]]

  # Plays turns in which the bots follow their rules, and the others the plans given. Returns
  # the plan of each bot in each turn, and the states after them.
  defp play_turns(state, turns) do
    {played, _} =
      Enum.map_reduce(turns, {state, %{}}, fn plans, {state, memories} ->
        bots = Sim.bot_plans(state, memories)
        state = play(state, Map.merge(plans, Map.new(bots, fn {id, %{plan: plan}} -> {id, plan} end)))
        memories = Map.new(bots, fn {id, %{memory: memory}} -> {id, memory} end)
        {{Map.new(bots, fn {id, %{plan: plan}} -> {id, summary(plan)} end), state}, {state, memories}}
      end)

    played
  end

  # How many tiles it walks, and what it aims at.
  defp summary(%{"move" => [], "aim" => nil}), do: :keep
  defp summary(%{"move" => move, "aim" => aim}), do: {length(move), aim}

  describe "with nobody to fight, a bot" do
    test "goes to within 2 tiles of its player, aims the way that one faces, and stays" do
      rows = ["3.......1...", "............", "............", "############", "2..........."]
      state = start(rows, %{1 => :a, 2 => :b, 3 => {:bot, :a}}, facing: %{1 => [0, 1]})

      assert [{%{3 => {6, [6, 7]}}, first}, {%{3 => :keep}, _}, {%{3 => {0, [0, 0]}}, _}] =
               play_turns(state, [%{}, %{1 => way([[1, 0], [-1, 0]])}, %{}])

      assert tile(first, 3) == [6, 0]
    end

    test "follows a player who walks on, together with the others, and none of them ends up stuck" do
      rows = ["234.............", "1...............", "................", "################", "5..............."]
      people = %{1 => :a, 2 => {:bot, :a}, 3 => {:bot, :a}, 4 => {:bot, :a}, 5 => :b}
      state = start(rows, people)
      walk = %{1 => way(List.duplicate([1, 0], 5))}
      {_, last} = state |> play_turns([walk, walk, walk, %{}, %{}]) |> List.last()

      for id <- 2..4 do
        assert Board.within?(List.to_tuple(tile(last, id)), List.to_tuple(tile(last, 1)), 2)
      end
    end

    test "stays where it is without a player" do
      state = start(["3.....1", "#######", "2......"], %{1 => :a, 2 => :b, 3 => {:bot, :a}}, @tough)
      state = put_in(state.characters[1].health, 0)
      assert [{%{3 => {0, [7, 0]}}, _}, {%{3 => :keep}, _}] = play_turns(state, [%{}, %{}])
    end
  end

  describe "with an enemy, a bot" do
    test "stands and aims at one in reach, and keeps a cone that covers it" do
      state = start(["3......2", "........", "1......."], %{1 => :a, 2 => :b, 3 => {:bot, :a}}, @tough)
      assert [{%{3 => {0, [7, 0]}}, _}, {%{3 => :keep}, after_turn}] = play_turns(state, [%{}, %{}])
      assert health(after_turn, 2) < 100_000
    end

    test "goes straight for one that is too far away, until it is in range" do
      state = start(["3..............2", "1..............."], %{1 => :a, 2 => :b, 3 => {:bot, :a}}, @tough)
      # An SMG reaches 10 tiles.
      assert [{%{3 => {5, [15, 0]}}, after_turn}, {%{3 => :keep}, _}] = play_turns(state, [%{}, %{}])
      assert tile(after_turn, 3) == [5, 0]
    end

    test "goes for one that only its player sees, behind a wall" do
      # 3 is in range of 2, and does not see it.
      state = start(["3...#2", "....#.", "......", ".....1"], %{1 => :a, 2 => :b, 3 => {:bot, :a}}, @tough)
      assert [%{id: 2}] = Sim.view(state, :a).enemies
      assert [{%{3 => {moved, [5, 0]}}, after_turn}] = play_turns(state, [%{}])
      assert moved > 2
      # The first tile with a clear line, and not the one next to 2.
      assert tile(after_turn, 3) == [4, 2]
    end

    test "goes where the squad saw one last" do
      # 2 goes round the corner at the far end, where nobody sees it.
      rows = ["3..........2", "1##########.", "###########.", "4..........."]
      state = start(rows, %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => :b}, @tough)
      state = play(state, %{2 => way([[0, 1], [0, 1]])})
      assert %{enemies: [], ghosts: [%{id: 2, tile: [11, 0]}]} = Sim.view(state, :a)
      assert %{3 => %{preview: preview}} = Sim.bot_plans(state, %{})
      assert {preview.end.tile, preview.cone.target} == {[1, 0], [11, 0]}
    end

    test "leaves one alone that the squad saw die" do
      rows = ["3....2", "1.....", "######", "4....."]
      people = %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => :b}
      state = start(rows, people, constants: certain(health: 25))
      assert [{%{3 => {0, [5, 0]}}, _}, {%{3 => plan}, last}] = play_turns(state, [%{}, %{}])
      assert health(last, 2) == 0
      # The way that its player faces.
      assert plan == {0, [7, 0]}
    end
  end

  describe "a shot that the squad hears" do
    # 2 shoots 4 behind the wall. 3 is out of earshot, and its player is not.
    @rows ["3..........1....", "###############.", "..........2..4.."]

    defp loud(loud) do
      [constants: certain(health: 100_000, guns: guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => loud}))]
    end

    test "brings a bot, and is forgotten" do
      people = %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => :hunter}
      shot = %{2 => way([], [13, 2])}

      for {loud, going} <- [{3, [10, 2]}, {2, nil}] do
        state = start(@rows, people, loud(loud))
        state = play(state, shot)
        assert %{enemies: [], ghosts: []} = Sim.view(state, :a)
        %{3 => bot} = Sim.bot_plans(state, %{})
        # Without it, the bot goes to its player, who looks east.
        assert List.last(bot.preview.move.path) == [6, 0]
        assert {loud, bot.memory.heard} == {loud, going && List.to_tuple(going)}
        assert {loud, bot.preview.cone.target} == {loud, if(going, do: [10, 2], else: [15, 0])}
      end
    end
  end

  test "a bot is not told of an enemy that the squad does not see or hear" do
    rows = ["3.....1...", "##########", "2....4...."]
    people = %{1 => :a, 3 => {:bot, :a}}
    hidden = %{2 => :b, 4 => :sentry}
    opts = [constants: certain(health: 1000, guns: guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => 1}))]

    [with_them, without] =
      for people <- [Map.merge(people, hidden), people] do
        state = start(rows, people, opts)
        shots = if people[2], do: %{2 => way([], [5, 2])}, else: %{}
        for {plans, _} <- play_turns(state, [shots, shots, %{}]), do: plans
      end

    assert with_them == without
  end
end
