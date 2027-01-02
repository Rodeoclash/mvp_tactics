defmodule Tactics.Sim.BotTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder

  @tough [constants: [health: 100_000]]

  # Plays turns in which the bots follow their rules, and the others the plans given. `drafts` are
  # what the bots are told of their players in every turn. Returns the plan of each bot in each turn,
  # and the states after them.
  defp play_turns(state, turns, drafts \\ %{}) do
    {played, _} =
      Enum.map_reduce(turns, {state, %{}}, fn plans, {state, memories} ->
        bots = plan_bots(state, memories, drafts)
        state = play(state, Map.merge(plans, Map.new(bots, fn {id, %{plan: plan}} -> {id, plan} end)))
        memories = Map.new(bots, fn {id, %{memory: memory}} -> {id, memory} end)
        {{Map.new(bots, fn {id, %{plan: plan}} -> {id, summary(plan)} end), state}, {state, memories}}
      end)

    played
  end

  defp near?(tile, other), do: Board.within?(List.to_tuple(tile), List.to_tuple(other), 2)

  defp way_of(from, to), do: Board.direction(List.to_tuple(from), List.to_tuple(to))

  defp squads(people) do
    for {id, side, kind} <- people, do: %{id: id, side: side, kind: kind, gun: Sim.default_gun(constants(), kind)}
  end

  defp way_to(board, from, to) do
    {:ok, path} = Pathfinder.path(board, MapSet.new(), MapSet.new(), List.to_tuple(from), to)
    length(path)
  end

  # How many tiles it walks, and what it aims at.
  defp summary(%{"move" => [], "aim" => nil}), do: :keep
  defp summary(%{"move" => move, "aim" => aim}), do: {length(move), aim}

  describe "with nobody to fight, a bot" do
    test "goes to within 2 tiles of its player, and stays with its cone" do
      rows = ["3.......1...", "............", "............", "############", "2..........."]
      state = start(rows, %{1 => :a, 2 => :b, 3 => {:bot, :a}})

      staying = %{1 => draft(nil, [11, 0])}
      assert [{%{3 => {6, _}}, first}, {%{3 => :keep}, _}] = play_turns(state, [%{}, %{}], staying)
      assert tile(first, 3) == [6, 0]
    end

    test "goes where the plan of its player ends, and plans anew when that changes" do
      rows = ["3.1...........", "..............", "..............", "##############", "2............."]
      state = start(rows, %{1 => :a, 2 => :b, 3 => {:bot, :a}})

      ends =
        for {move, aim} <- [{nil, [12, 0]}, {[7, 0], nil}, {[5, 2], nil}, {[2, 2], nil}] do
          %{3 => %{preview: preview}} = Sim.bot_plans(state, :a, %{}, %{1 => draft(move, aim)})
          assert near?(preview.end.tile, preview!(state, 1, move, aim).end.tile)
          preview.end.tile
        end

      assert hd(ends) == [0, 0]
      assert length(Enum.uniq(ends)) > 2
    end

    test "aims a way that neither its player nor the bots before it cover" do
      rows = List.duplicate(".............", 5) ++ ["......1......", ".....3.4.....", "......5......"]
      rows = rows ++ List.duplicate(".............", 5) ++ ["#############", "2............"]
      people = %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => {:bot, :a}, 5 => {:bot, :a}}
      state = start(rows, people)

      for aim <- [[12, 5], [6, 0], [0, 11], nil], move <- [nil, [6, 3]] do
        plans = Sim.bot_plans(state, :a, %{}, %{1 => draft(move, aim)})
        previews = [preview!(state, 1, move, aim) | Enum.map([3, 4, 5], &plans[&1].preview)]
        ways = for %{cone: %{target: target}, end: %{tile: tile}} <- previews, do: way_of(tile, target)
        assert length(ways) >= 3
        assert {aim, move, Enum.uniq(ways)} == {aim, move, ways}
      end
    end

    test "gets out of the way of its player" do
      # Onto the tile of the bot, and past it where there is no way round.
      for rows <- [["1.3.....", "........", "########", "2......."], ["1.3.....", "########", "2......."]], x <- [2, 4] do
        state = start(rows, %{1 => :a, 2 => :b, 3 => {:bot, :a}})
        draft = draft([x, 0])
        {:ok, %{plan: plan}} = Sim.plan(state, 1, draft)
        %{3 => bot} = Sim.bot_plans(state, :a, %{}, %{1 => draft})
        assert {rows, x, state |> play(%{1 => plan, 3 => bot.plan}) |> tile(1)} == {rows, x, [x, 0]}
      end
    end

    test "follows a player who walks on, together with the others, and none of them ends up stuck" do
      rows = ["234.............", "1...............", "................", "################", "5..............."]
      people = %{1 => :a, 2 => {:bot, :a}, 3 => {:bot, :a}, 4 => {:bot, :a}, 5 => :b}
      state = start(rows, people)

      last =
        Enum.reduce([[5, 1], [10, 1], [15, 1], nil], state, fn move, state ->
          bots = Sim.bot_plans(state, :a, %{}, %{1 => draft(move)})

          state =
            play(state, bots |> Map.new(fn {id, %{plan: plan}} -> {id, plan} end) |> Map.put(1, plan!(state, 1, move)))

          for id <- 2..4, do: assert(near?(tile(state, id), tile(state, 1)))
          state
        end)

      assert tile(last, 1) == [15, 1]
    end
  end

  describe "until a player has planned something, bots" do
    test "go ahead towards the other squad's start, and then go with the player" do
      for board <- [yard01(), office01()] do
        {:ok, state} =
          Sim.new(constants(), board, 1, squads([{1, :a, :player}, {2, :a, :bot}, {3, :a, :bot}, {4, :b, :player}]))

        goal = hd(board.starts.b).tile
        plans = fn drafts -> Sim.bot_plans(state, :a, %{}, drafts) end
        ahead = plans.(%{})

        for id <- 2..3 do
          before = way_to(board, tile(state, id), goal)
          assert way_to(board, ahead[id].preview.end.tile, goal) < before
        end

        # Neither is a plan: a draft that was cleared, and a move to where one stands.
        assert plans.(%{1 => draft(nil)}) == ahead
        assert plans.(%{1 => draft(tile(state, 1))}) == ahead

        # With an aim alone the player stays, and so do they.
        planned = plans.(%{1 => draft(nil, tile(state, 2))})
        for id <- 2..3, do: assert(near?(planned[id].preview.end.tile, tile(state, 1)))
      end
    end

    test "go with the players as soon as one of them has planned" do
      rows = ["1.4...................", "3.....................", "######################", "2....................."]
      state = start(rows, %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => :a})
      %{3 => bot} = Sim.bot_plans(state, :a, %{}, %{1 => draft(nil), 4 => draft([3, 1])})
      assert near?(bot.preview.end.tile, tile(state, 1)) or near?(bot.preview.end.tile, [3, 1])
    end

    test "fight all the same if there is somebody to fight" do
      state = start(["3......2", "........", "1......."], %{1 => :a, 2 => :b, 3 => {:bot, :a}})
      assert %{3 => %{preview: %{move: nil, cone: %{target: [7, 0]}}}} = Sim.bot_plans(state, :a, %{}, %{})
    end
  end

  describe "a squad without a player" do
    test "goes for the nearest of the other squads first, and for none that it knows to be dead" do
      people = %{1 => {:bot, :a}, 2 => {:bot, :b}, 3 => {:bot, :c}}
      state = start(["3....1.........2", "................"], people, constants: [sight_range: 2])
      lead = fn state, memories -> Sim.bot_plans(state, :a, memories, %{})[1] end

      assert %{preview: %{end: %{tile: [0, 0]}}, memory: %{goal: {0, 0}}} = lead.(state, %{})

      # It stands where it was, and has been there.
      been = %{1 => %{heard: nil, quiet: 0, goal: nil, been: [{0, 0}]}}
      assert %{preview: %{end: %{tile: [11, 0]}}, memory: %{goal: {15, 0}}} = lead.(state, been)

      dead = put_in(state.knowledge[:a].bodies, %{3 => {0, 0}})
      assert %{memory: %{goal: {15, 0}}} = lead.(dead, %{})
    end

    test "is led by its first bot towards the start of the other squad, and the others go with it" do
      for board <- [yard01(), office01()] do
        roster = squads([{1, :a, :player}, {2, :b, :bot}, {3, :b, :bot}, {4, :b, :bot}, {5, :hostile, :hunter}])
        {:ok, state} = Sim.new(constants(), board, 1, roster)
        goal = hd(board.starts.a).tile
        plans = Sim.bot_plans(state, :b, %{}, %{})
        before = way_to(board, tile(state, 2), goal)
        assert length(plans[2].preview.move.path) in 5..6
        assert way_to(board, plans[2].preview.end.tile, goal) == before - length(plans[2].preview.move.path)
        # A door that only one can go through at a time may keep the last one a tile behind.
        [lead | others] = for id <- 2..4, do: List.to_tuple(plans[id].preview.end.tile)
        for tile <- others, do: assert(Board.within?(tile, lead, 3))

        after_turn = play(state, Map.new(plans, fn {id, %{plan: plan}} -> {id, plan} end))
        for id <- 2..4, do: assert(way_to(board, tile(after_turn, id), goal) < way_to(board, tile(state, id), goal))
      end
    end

    test "goes for the posts if there is no other squad, but for those whose hostile it has seen dead" do
      rows = ["..........", ".1........", "2.....3...", "####.#####", "####.#####", ".........4"]
      people = %{1 => :a, 2 => {:bot, :a}, 3 => :hunter, 4 => :hunter}
      state = start(rows, people, constants: [sight_range: 2])
      state = put_in(state.characters[1].health, 0)
      assert %{2 => %{preview: %{end: %{tile: [6, 2]}}}} = Sim.bot_plans(state, :a, %{}, %{})

      state = put_in(state.knowledge[:a].bodies, %{3 => {6, 2}})
      assert %{2 => %{preview: %{end: %{tile: [5, 5]}}}} = Sim.bot_plans(state, :a, %{}, %{})
      state = put_in(state.knowledge[:a].bodies, %{3 => {6, 2}, 4 => {9, 5}})
      # What is left is its own start, where it is.
      assert %{2 => %{preview: %{move: nil}}} = Sim.bot_plans(state, :a, %{}, %{})
    end

    test "moves on from the other start when it finds nobody, round the posts and back to its own" do
      {:ok, state} = Sim.new(constants(), office01(), 1, squads([{1, :a, :player}, {2, :b, :bot}]))
      [there, home] = for side <- [:a, :b], do: hd(state.board.starts[side]).tile
      # Nobody is left to be found.
      state = put_in(state.characters[1].health, 0)
      state = put_in(state.characters[2].tile, there)

      assert [first | _] = turns = play_turns(state, List.duplicate(%{}, 30))
      assert {%{2 => {tiles, _}}, _} = first
      assert tiles > 0

      # It never stands still, and gets to every post, and home.
      assert Enum.all?(turns, &match?({%{2 => {tiles, _}}, _} when tiles > 0, &1))

      been_to? = fn place ->
        Enum.any?(turns, fn {_, %{board: board, open: open} = state} ->
          tile = state.characters[2].tile
          Board.within?(tile, place, 2) or Board.sees?(board, open, tile, place, 18)
        end)
      end

      assert Enum.reject([home | Enum.map(state.board.posts, & &1.tile)], been_to?) == []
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
      assert %{3 => %{preview: preview}} = plan_bots(state, %{})
      assert {preview.end.tile, preview.cone.target} == {[1, 0], [11, 0]}
    end

    test "leaves one alone that the squad saw die" do
      rows = ["3....2", "1.....", "######", "4....."]
      people = %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => :b}
      state = start(rows, people, constants: certain(health: 25))
      assert [{%{3 => {0, [5, 0]}}, _}, {%{3 => plan}, last}] = play_turns(state, [%{}, %{}])
      assert health(last, 2) == 0
      # Its cone covers a way that nobody else does, so it stays up.
      assert plan == :keep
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
        %{3 => bot} = plan_bots(state, %{}, %{1 => draft(nil, [1, 0])})
        # Without it, the bot goes to its player, who aims west, and aims the other way.
        assert List.last(bot.preview.move.path) == [6, 0]
        assert {loud, bot.memory.heard} == {loud, going && List.to_tuple(going)}
        assert {loud, bot.preview.cone.target} == {loud, if(going, do: [10, 2], else: [15, 0])}
      end
    end
  end

  test "a bot is not told of an enemy that the squad does not see or hear" do
    rows = ["3.....1...", "##########", "2....4...."]
    people = %{1 => :a, 3 => {:bot, :a}}
    hidden = %{2 => :b, 4 => :hunter}
    opts = [constants: certain(health: 1000, guns: guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => 1}))]

    [with_them, without] =
      for people <- [Map.merge(people, hidden), people] do
        state = start(rows, people, opts)
        shots = if people[2], do: %{2 => way([], [5, 2])}, else: %{}

        for drafts <- [%{}, %{1 => draft(nil, [9, 0])}],
            {plans, _} <- play_turns(state, [shots, shots, %{}], drafts),
            do: plans
      end

    assert with_them == without
  end
end
