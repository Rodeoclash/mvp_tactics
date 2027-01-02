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
      been = %{1 => %{lead.(state, %{}).memory | goal: nil, been: [{0, 0}]}}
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

    test "leaves one alone that the squad saw die" do
      rows = ["3....2", "1.....", "######", "4....."]
      people = %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => :b}
      state = start(rows, people, constants: certain(health: 100, bot_retreat_health: 0, guns: guns(%{"damage" => 100})))
      assert [{%{3 => {0, [5, 0]}}, _}, {%{3 => plan}, last}] = play_turns(state, [%{}, %{}])
      assert health(last, 2) == 0
      # Its cone covers a way that nobody else does, so it stays up.
      assert plan == :keep
    end
  end

  # An enemy that stands in the squad's sight, and a bot that plans for the first time.
  defp closes_in(rows, opts \\ []) do
    people =
      for {id, person} <- %{1 => :a, 2 => :b, 3 => {:bot, :a}, 4 => {:bot, :a}}, in_rows?(rows, id), do: {id, person}

    state = start(rows, Map.new(people), opts)

    state =
      Enum.reduce(opts[:health] || %{}, state, fn {id, health}, state -> put_in(state.characters[id].health, health) end)

    state
    |> plan_bots(%{}, opts[:drafts] || %{})
    |> Map.new(fn {id, %{preview: preview}} -> {id, {preview.end.tile, preview.cone}} end)
  end

  defp in_rows?(rows, id), do: Enum.any?(rows, &String.contains?(&1, Integer.to_string(id)))

  describe "a bot that closes in" do
    test "goes no further than it can and still have its cone armed in the same turn" do
      # An SMG reaches 10 tiles and arms in one step, a rifle 16 and in two.
      for {row, gun, goes_to} <- [
            {"3...............2", "smg", 6},
            # A tile more would take a step more than there is.
            {"3................2", "smg", 0},
            {"3....................2", "rifle", 5},
            # Opening the door takes a step too.
            {"3..+...........2", "smg", 5},
            {"3..+............2", "smg", 2}
          ] do
        beside = String.duplicate("#", String.length(row) - 1) <> "1"
        %{3 => {tile, cone}} = closes_in([row, beside], guns: %{3 => gun})
        assert {row, tile} == {row, [goes_to, 0]}
        assert cone.from_step <= 8
      end
    end

    test "takes cover before a corner, and a corner before open floor" do
      assert %{3 => {[3, 1], %{target: [13, 1]}}} = closes_in(["################", "3............2.."])
      assert %{3 => {[5, 1], %{target: [13, 1]}}} = closes_in(["######.#########", "3............2.."])

      assert %{3 => {[6, 2], %{target: [13, 1]}}} =
               closes_in(["######.#########", "3............2..", ".......o........"])
    end

    test "goes round out of sight, and aims at the corner that the enemy would come round" do
      # The straight way is in view all along, and the one behind the wall is not.
      rows = ["3.................2", ".################..", "..................."]
      assert %{3 => {[5, 2], _}} = closes_in(rows)

      # Only the player sees the enemy, which is at the end of a corridor round the corner.
      rows = ["3............", "############.", "############.", "############.", "############2", "############1"]
      assert %{3 => {[6, 0], %{tiles: tiles}}} = closes_in(rows)
      assert [12, 0] in tiles
    end

    test "waits for an enemy that is near by walking" do
      # The tile at the bottom next to the wall is the first from which one sees round it.
      rows = ["3...#2", "....#.", "......", ".....1"]
      assert %{3 => {[0, 0], %{target: [4, 2]}}} = closes_in(rows)
      assert %{3 => {[4, 2], %{target: [5, 0]}}} = closes_in(rows, constants: [bot_hold_range: 0])
    end

    test "waits for an enemy that was seen coming, and not for one that stands" do
      state = start(["3................2"], %{2 => :b, 3 => {:bot, :a}}, @tough)
      %{3 => %{memory: memory}} = plan_bots(state, %{})
      came = play(state, %{2 => way([[-1, 0], [-1, 0], [-1, 0]])})

      assert %{3 => %{preview: waiting, memory: memory}} = plan_bots(came, %{3 => memory})
      assert %{move: nil, cone: %{target: [10, 0]}} = waiting
      assert %{3 => %{preview: %{end: %{tile: [4, 0]}}}} = came |> play() |> plan_bots(%{3 => memory})
    end

    test "does not end next to another of its squad" do
      rows = ["................", "3..............2", "4...............", "................", "................"]
      %{3 => {[x, y], _}, 4 => {[other_x, other_y], _}} = closes_in(rows)
      assert [x, y] == [5, 1]
      assert max(abs(other_x - x), abs(other_y - y)) > 1
      # Alone it goes to the same one, and the nearest after it are all next to it.
      assert %{4 => {[5, 1], _}} = closes_in(["................", "...............2", "4..............."])
    end

    test "comes from another side than who covers the place already" do
      rows = [".1...3.....", "....###....", "...........", "...........", ".....2....."]
      opts = [constants: [bot_hold_range: 0]]
      assert %{3 => {[3, 1], _}} = closes_in(rows, [drafts: %{1 => draft(nil, [1, 4])}] ++ opts)
      assert %{3 => {[7, 1], _}} = closes_in(rows, [drafts: %{1 => draft(nil, [5, 4])}] ++ opts)
    end
  end

  describe "a bot that is hurt" do
    @alcove ["3.............2", "##.############"]

    test "backs off out of sight of an enemy that it cannot reach, and aims at the corner" do
      assert %{3 => {[2, 1], %{target: [3, 0]}}} = closes_in(@alcove, health: %{3 => 50})
      assert %{3 => {[4, 0], %{target: [14, 0]}}} = closes_in(@alcove, health: %{3 => 51})
    end

    test "stands and fires at one that it can reach" do
      assert %{3 => {[0, 0], %{target: [9, 0]}}} = closes_in(["3........2", "##.#######"], health: %{3 => 50})
    end

    test "waits there until it forgets the enemy, and then goes on" do
      state = start(@alcove, %{2 => :b, 3 => {:bot, :a}})
      state = put_in(state.characters[3].health, 50)
      turns = play_turns(state, List.duplicate(%{}, 4))
      assert [{2, [3, 0]}, :keep, :keep, {tiles, _}] = Enum.map(turns, fn {plans, _} -> plans[3] end)
      assert tiles > 0
    end
  end

  test "the same knowledge gives the same plans, whatever else is true" do
    :rand.seed(:exsss, 11)
    roster = squads(for {side, n} <- Enum.with_index(squads()), id <- 1..4, do: {4 * n + id, side, :bot})
    {:ok, state} = Sim.new(constants(), office01(), 1, roster)

    Enum.reduce(1..10, {state, %{}}, fn _, {state, memories} ->
      bots = plan_bots(state, memories)

      for side <- squads(),
          do:
            assert(
              Sim.bot_plans(scramble(state, side), side, memories, %{}) ==
                Map.filter(bots, fn {id, _} -> state.characters[id].side == side end)
            )

      memories = Map.new(bots, fn {id, %{memory: memory}} -> {id, memory} end)
      {play(state, Map.new(bots, fn {id, %{plan: plan}} -> {id, plan} end)), memories}
    end)
  end

  # The living enemies that a squad does not see stand somewhere else, and all enemies have another
  # health and no cone.
  defp scramble(state, side) do
    seen = state.knowledge[side].seen

    characters =
      Map.new(state.characters, fn
        {id, %{side: other, health: health} = enemy} when other != side and health > 0 ->
          tile = if id in seen, do: enemy.tile, else: List.to_tuple(random_tile(state.board))
          {id, %{enemy | tile: tile, health: 1, cone: nil}}

        own ->
          own
      end)

    %{state | characters: characters}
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
        assert List.last(bot.preview.move.path) == [6, 0]
        assert {loud, bot.memory.heard} == {loud, going && List.to_tuple(going)}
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
