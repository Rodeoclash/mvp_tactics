defmodule Tactics.SimTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim

  # Somebody out of everyone's way, so that a match has two sides.
  @open [
    "1.........",
    "..........",
    "..........",
    "..........",
    "##########",
    "2........."
  ]
  @people %{1 => :a, 2 => :b}

  describe "load_map/3" do
    setup do
      types = File.read!("priv/types.json")
      %{map: "priv/maps/yard01.json" |> File.read!() |> Jason.decode!(), types: types}
    end

    test "refuses files that are not a map", %{map: map, types: types} do
      load = fn changes -> map |> Map.merge(changes) |> Jason.encode!() |> Sim.load_map(types, squads()) end
      start = fn place -> %{"starts" => %{map["starts"] | "a" => [place]}} end
      floor = fn turn -> put_in(map["palette"]["."]["turn"], turn) end

      assert {:ok, _} = load.(%{})
      assert Sim.load_map("{", types, squads()) == {:error, :invalid_json}
      assert Sim.load_map("{}", types, squads()) == {:error, :invalid_map}
      assert load.(%{"levels" => [["..", "."]]}) == {:error, :invalid_levels}
      assert load.(%{"levels" => map["levels"] ++ map["levels"]}) == {:error, :invalid_levels}
      assert load.(%{"name" => nil}) == {:error, :invalid_map}
      assert load.(%{"levels" => [["?"]]}) == {:error, :unknown_tile}
      assert load.(%{"palette" => %{"." => %{"terrain" => "lava", "object" => nil}}}) == {:error, :invalid_palette}
      assert load.(%{"palette" => %{"." => %{"terrain" => "wall", "object" => nil}}}) == {:error, :invalid_palette}
      assert {:ok, _} = load.(floor.(3))
      for turn <- [4, -1, "1", nil], do: assert(load.(floor.(turn)) == {:error, :invalid_palette})
      assert load.(%{"starts" => Map.delete(map["starts"], "d")}) == {:error, :invalid_starts}
      assert load.(start.(%{"tile" => [0, 0], "facing" => [1, 0]})) == {:error, :invalid_starts}
      assert load.(start.(%{"tile" => [2, 11], "facing" => [0, 0]})) == {:error, :invalid_starts}
      assert load.(start.(%{"tile" => [2, 11]})) == {:error, :invalid_starts}
      assert load.(%{"posts" => Enum.take(map["posts"], 7)}) == {:error, :too_few_posts}
      assert load.(%{"posts" => [%{} | map["posts"]]}) == {:error, :invalid_posts}
      assert load.(%{"posts" => [hd(map["posts"]) | map["posts"]]}) == {:error, :tile_used_twice}
    end

    test "refuses types that are not complete", %{map: map, types: types} do
      types = Jason.decode!(types)
      load = fn types -> Sim.load_map(Jason.encode!(map), Jason.encode!(types), squads()) end

      assert load.(%{}) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["wall"]["colour"], "grey")) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["wall"]["see"], nil)) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["glass"]["breaks"], "yes")) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["desk"]["model"], "../desk")) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["floor"], types["terrains"]["floor"])) == {:error, :invalid_types}
    end

    test "gives a map whose rules follow from the properties alone", %{map: map, types: types} do
      # The same layout under other characters and other names.
      rename = fn text ->
        Enum.reduce([{"#", "W"}, {"+", "D"}, {"o", "l"}], text, fn {from, to}, text -> String.replace(text, from, to) end)
      end

      entry = &%{"terrain" => "grass", "object" => &1, "turn" => 1}

      renamed = %{
        map
        | "levels" => Enum.map(map["levels"], fn rows -> Enum.map(rows, rename) end),
          "palette" => %{"." => entry.(nil), "W" => entry.("rock"), "D" => entry.("gate"), "l" => entry.("hedge")}
      }

      %{"terrains" => terrains, "objects" => objects} = Jason.decode!(types)

      renamed_types = %{
        "terrains" => %{"grass" => terrains["floor"]},
        "objects" => %{"rock" => objects["wall"], "gate" => objects["door"], "hedge" => objects["low_cover"]}
      }

      {:ok, renamed} = Sim.load_map(Jason.encode!(renamed), Jason.encode!(renamed_types), squads())
      hash = fn map -> constants() |> Sim.new(map, 1, full_roster()) |> elem(1) |> Sim.hash() end
      assert hash.(renamed) == hash.(yard01())
    end

    test "is shown with its levels, palette, and types" do
      {:ok, state} = Sim.new(constants(), yard01(), 1, full_roster())
      assert %{width: 36, height: 24, levels: [rows], palette: palette, types: types} = Sim.view(state, :a).map
      assert length(rows) == 24
      assert palette["#"] == %{terrain: "floor", object: "wall", turn: 0}
      assert palette["."] == %{terrain: "floor", object: nil, turn: 0}

      for {_, type} <- types do
        assert type |> Map.keys() |> Enum.sort() == [:breaks, :colour, :cover, :height, :model, :see, :walk]
      end

      heights = %{"floor" => 0, "low_cover" => 2, "wall" => 4, "door" => 4}
      assert types |> Map.take(Map.keys(heights)) |> Map.new(fn {id, type} -> {id, type.height} end) == heights
      assert %{walk: false, see: true, breaks: true, model: "glass"} = types["glass"]
    end
  end

  describe "new/4" do
    test "refuses constants that are missing, unknown, or make no sense" do
      new = &Sim.new(&1, yard01(), 1, full_roster())

      assert {:ok, _} = new.(constants())
      assert new.(Keyword.delete(constants(), :health)) == {:error, {:missing_constants, [:health]}}
      assert new.(constants(team_size: 4)) == {:error, {:unknown_constants, [:team_size]}}
      assert new.(constants(health: 99.5)) == {:error, {:invalid_constant, :health}}
      assert new.(constants(move_max: 0)) == {:error, {:invalid_constant, :move_max}}
      assert new.(constants(default_gun: "bow")) == {:error, {:invalid_constant, :default_gun}}

      for {key, value} <- [
            {"range", 1},
            {"arm", 0},
            {"cycle", 0},
            {"cone", "huge"},
            {"damage", nil},
            {"loud", nil},
            {"id", "same"}
          ] do
        assert new.(constants(guns: guns(%{key => value}))) == {:error, {:invalid_constant, :guns}}
      end

      assert new.(constants(sight_arc_deg: 120)) == {:error, {:invalid_constant, :sight_arc_deg}}
    end

    test "refuses a roster that does not fit" do
      new = &Sim.new(constants(), yard01(), 1, &1)
      player = %{id: 1, side: :a, kind: :player, gun: "smg"}

      assert new.([player, player]) == {:error, :invalid_roster}
      assert new.([%{player | kind: :hunter}]) == {:error, :invalid_roster}
      assert new.([%{player | side: :e}]) == {:error, :invalid_roster}
      assert new.([%{player | gun: "bow"}]) == {:error, :invalid_roster}
      assert new.([Map.delete(player, :gun)]) == {:error, :invalid_roster}
      assert new.(for id <- 1..5, do: %{player | id: id}) == {:error, :too_many_characters}
    end
  end

  describe "a move" do
    test "goes one tile a step, in any of 8 directions" do
      state = start(["...", ".1.", "...", "###", "2.."], @people)

      for dx <- -1..1, dy <- -1..1, {dx, dy} != {0, 0} do
        %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => way([[dx, dy]])})
        assert {tile(after_turn, 1), facing(after_turn, 1)} == {[1 + dx, 1 + dy], [dx, dy]}
        assert actions(trace, 1) == ["move" | List.duplicate("idle", 7)]
      end
    end

    test "does not go diagonally between two blocked tiles" do
      state = start(["1#.", "o..", "###", "2.."], @people)
      assert state |> play(%{1 => way([[1, 1]])}) |> tile(1) == [0, 0]

      state = start(["1#.", "...", "###", "2.."], @people)
      assert state |> play(%{1 => way([[1, 1]])}) |> tile(1) == [1, 1]
    end

    test "ends at a wall, low cover, and the edge of the map" do
      state = start(["#1o", "...", "###", "2.."], @people)

      for direction <- [[-1, 0], [1, 0], [0, -1]] do
        [step | _] = Sim.resolve(state, %{1 => way([direction, [0, 1]])}).trace
        assert step.moves[1] == %{path: [], opened: nil, stopped: true}
        assert state |> play(%{1 => way([direction, [0, 1]])}) |> tile(1) == [1, 0]
      end
    end

    test "covers `move_max` tiles at most, and says when it is cut short" do
      state = start(@open, @people)
      preview = preview!(state, 1, [9, 0])
      assert %{path: [_, _, _, _, _, [6, 0]], steps: 6, complete: false} = preview.move
      assert %{tile: [6, 0], facing: [1, 0]} = preview.end
      assert Enum.map(preview.steps, & &1.action) == List.duplicate("move", 6) ++ ["arm", "armed"]
      assert preview!(state, 1, [6, 0]).move.complete

      far = start(@open, @people, constants: [move_max: 20])
      assert %{steps: 8, complete: false} = preview!(far, 1, [9, 0]).move
    end

    test "to where the character stands is none" do
      state = start(@open, @people)
      assert Sim.plan(state, 1, draft([0, 0], [3, 0])) == Sim.plan(state, 1, draft(nil, [3, 0]))
      assert %{move: nil, cone: nil, shots: 0} = preview!(state, 1, [0, 0])
    end

    test "spends a step on each closed door" do
      state = start(["1.+...", "######", "2....."], @people)
      preview = preview!(state, 1, [5, 0], [4, 0])
      assert Enum.map(preview.steps, & &1.action) == ~w(move open move move move move arm armed)
      assert %{path: [_, _, _, _, [5, 0]], steps: 6, complete: true} = preview.move

      # With the turn over as the door opens, the character stands in front of it.
      state = start(["1.+...", "######", "2....."], @people, constants: [steps_per_turn: 2])
      plan = plan!(state, 1, [5, 0])
      assert %{path: [[1, 0]], steps: 2, complete: false} = preview!(state, 1, [5, 0]).move
      state = play(state, %{1 => plan})
      assert tile(state, 1) == [1, 0]
      assert MapSet.member?(state.open, {2, 0})
    end
  end

  describe "reach/2" do
    test "has the tiles to which a move previews as complete, and no others" do
      # Next to a closed door, with somebody of the squad close by.
      for board <- [yard01(), office01()] do
        {:ok, state} = Sim.new(constants(), board, 1, full_roster())
        {tile, beyond} = beside_door(board)
        state = put_in(state.characters[2].tile, tile)
        state = put_in(state.characters[1].tile, tile)

        complete =
          for y <- 0..(board.height - 1),
              x <- 0..(board.width - 1),
              {:ok, %{preview: %{move: %{complete: true}}}} <- [Sim.plan(state, 1, draft([x, y]))],
              do: [x, y]

        assert Sim.reach(state, 1) == complete
        assert beyond in complete
        refute Tuple.to_list(tile) in complete
      end
    end

    # A tile next to a closed door, and the one behind the door.
    defp beside_door(board) do
      hd(
        for {x, y} <- board.doors,
            {dx, dy} <- [{1, 0}, {0, 1}],
            {from, to} = {{x - dx, y - dy}, {x + dx, y + dy}},
            Enum.all?([from, to], &Sim.Board.standable?(board, MapSet.new(), &1)),
            do: {from, Tuple.to_list(to)}
      )
    end

    test "counts a step for each closed door, and is empty for the dead" do
      rows = ["1+.+.+..", "########", "2......."]
      state = start(rows, @people)
      # The fifth tile is the door that is opened in step 7 and entered in step 8.
      assert Sim.reach(state, 1) == for(x <- 1..5, do: [x, 0])
      assert Sim.reach(put_in(state.characters[1].health, 0), 1) == []
    end

    test "is not widened by a door that the squad has not seen open" do
      state = start(["1..+++2."], @people, constants: [sight_range: 2])
      before = Sim.reach(state, 1)
      assert before == for(x <- 1..5, do: [x, 0])

      state = play(state, %{2 => way([[-1, 0]])})
      assert MapSet.member?(state.open, {5, 0})
      assert Sim.reach(state, 1) == before
      # Knowing of it would save the step that it takes to get one tile further.
      assert Sim.reach(put_in(state.knowledge[:a].open, state.open), 1) == before ++ [[6, 0]]
    end
  end

  describe "an aim" do
    # By gun: how many steps it arms, and how many after that lie between two shots.
    @guns [{"shotgun", 1, 2}, {"smg", 1, 1}, {"rifle", 2, 2}]

    test "begins the step after the move, and is armed once the gun has come up" do
      for {gun, arm, cycle} <- @guns, tiles <- [0, 3, 6] do
        # 2 stands still at the end of the way of 1, two tiles on.
        row = "1" <> String.duplicate(".", tiles + 1) <> "2"
        state = start([row], @people, guns: %{1 => gun}, constants: certain(health: 1000))
        move = if tiles > 0, do: [tiles, 0]
        preview = preview!(state, 1, move, [tiles + 1, 0])
        armed = tiles + arm + 1
        assert %{from_step: ^armed, kept: false} = preview.cone

        %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, move, [tiles + 1, 0])})

        expected =
          List.duplicate("move", tiles) ++ List.duplicate("arm", arm) ++ List.duplicate("armed", max(8 - tiles - arm, 0))

        assert {gun, tiles, actions(trace, 1)} == {gun, tiles, expected}
        assert Enum.map(preview.steps, & &1.action) == expected

        fired = for step <- armed..8//cycle, do: {step, 1, 2}
        assert {gun, tiles, shots(trace)} == {gun, tiles, fired}
        assert preview.shots == length(fired)

        # It goes on in the next turn where this one left off.
        last = armed + cycle * length(fired) - 8
        assert shots(Sim.resolve(after_turn, %{}).trace) == for(step <- last..8//cycle, do: {step, 1, 2})
        kept = preview!(after_turn, 1, nil)
        assert %{kept: true, target: [_, 0]} = kept.cone
        assert kept.cone.from_step == max(armed - 8, 1)
        assert kept.shots == length(Enum.to_list(last..8//cycle))
      end
    end

    test "turns the character as it begins, however far round that is" do
      state = start(["..1..", "#####", "2...."], @people, constants: [sight_arc_deg: 180])
      trace = Sim.resolve(state, %{1 => plan!(state, 1, [4, 0], [0, 0])}).trace
      assert trace |> Enum.take(4) |> Enum.map(& &1.characters[1].facing) == [{1, 0}, {1, 0}, {-1, 0}, {-1, 0}]

      preview = preview!(state, 1, [4, 0], [0, 0])
      assert preview.start == %{tile: [2, 0], facing: [1, 0]}
      assert %{tile: [4, 0], facing: [-1, 0]} = preview.end
      assert Enum.map(preview.end.chances, &Enum.take(&1, 2)) == for(x <- 0..3, do: [x, 0])
    end

    test "that the move leaves no step for begins with the next turn" do
      state = start(["..1+..", "######", "2....."], @people, constants: [move_max: 7, steps_per_turn: 2])
      preview = preview!(state, 1, [4, 0], [1, 0])
      assert %{cone: %{from_step: 4}, shots: 0, end: %{tile: [3, 0], facing: [1, 0]}} = preview

      state = play(state, %{1 => plan!(state, 1, [4, 0], [1, 0])})
      assert facing(state, 1) == [1, 0]
      assert [%{cone: %{target: [1, 0], armed: false, tiles: tiles}}] = Sim.view(state, :a).own
      assert tiles == preview.cone.tiles
      assert %{cone: %{from_step: 2, kept: true}, end: %{facing: [-1, 0]}} = preview!(state, 1, nil)
      %{state: state, trace: trace} = Sim.resolve(state, %{})
      assert actions(trace, 1) == ["arm", "armed"]
      assert facing(state, 1) == [-1, 0]
    end
  end

  describe "a move without an aim" do
    test "aims as far as the gun reaches the way it walked last, and arms like any other aim" do
      # An SMG reaches 10 tiles, which is 7 diagonally.
      row = String.duplicate(".", 30)
      rows = ["1" <> String.duplicate(".", 29)] ++ List.duplicate(row, 15) ++ [String.duplicate("#", 30), "2"]
      state = start(rows, @people)

      for {move, target} <- [{[4, 0], [14, 0]}, {[3, 3], [10, 10]}, {[1, 4], [1, 14]}] do
        {:ok, %{plan: plan, preview: preview}} = Sim.plan(state, 1, draft(move))
        tiles = length(preview.move.path)
        assert %{target: ^target, kept: false, ahead: true, from_step: from_step} = preview.cone
        assert from_step == tiles + 2
        assert {:ok, %{plan: ^plan}} = Sim.plan(state, 1, draft(move, target))
        trace = Sim.resolve(state, %{1 => plan}).trace
        assert actions(trace, 1) == List.duplicate("move", tiles) ++ ["arm"] ++ List.duplicate("armed", 7 - tiles)
      end

      refute preview!(state, 1, [4, 0], [5, 5]).cone.ahead
    end

    test "aims at the last tile of the map that way" do
      state = start(@open, @people)
      assert %{target: [9, 0], ahead: true} = preview!(state, 1, [6, 0]).cone
      # Row 7 is the last of the arena that the helper builds.
      state = start(["1.", "..", "..", "2."], @people)
      assert %{target: [0, 6], ahead: true} = preview!(state, 1, [0, 2]).cone
    end

    test "aims through the door that it opens with its last step" do
      state = start(["1+...", "#####", "2...."], @people, constants: [steps_per_turn: 1])
      assert %{move: %{path: []}, cone: %{target: [7, 0], ahead: true}} = preview!(state, 1, [4, 0])
    end
  end

  describe "a cone that is up" do
    setup do
      state = start(@open, @people)
      %{state: play(state, %{1 => plan!(state, 1, nil, [5, 0])})}
    end

    test "is kept by a plan with neither move nor aim, and by none", %{state: state} do
      assert Sim.hash(play(state)) == Sim.hash(play(state, %{1 => plan!(state, 1, nil)}))
      assert Sim.empty_plan() == plan!(state, 1, nil)
      assert actions(Sim.resolve(state, %{}).trace, 1) == List.duplicate("armed", 8)
      assert %{cone: %{from_step: 1, kept: true}, shots: 8} = preview!(state, 1, nil)
      assert [%{cone: %{target: [5, 0], armed: true}}] = Sim.view(state, :a).own
    end

    test "is taken down by a move, in its first step", %{state: state} do
      [step | _] = Sim.resolve(state, %{1 => plan!(state, 1, [2, 0])}).trace
      assert step.characters[1].cone == nil
      assert %{kept: false, from_step: 4} = preview!(state, 1, [2, 0]).cone
    end

    test "is taken down by a move that gets nowhere", %{state: state} do
      assert cone(play(state, %{1 => way([[-1, 0]])}), 1) == nil
    end

    test "is taken down by another aim, which arms from the beginning", %{state: state} do
      for target <- [[5, 0], [0, 3]] do
        trace = Sim.resolve(state, %{1 => plan!(state, 1, nil, target)}).trace
        assert actions(trace, 1) == ["arm" | List.duplicate("armed", 7)]
      end
    end
  end

  describe "plans that were not made by plan/3" do
    test "raise if they break the rules" do
      state = start(@open, @people)

      for plan <- [
            way([[2, 0]]),
            way([[0, 0]]),
            way([["fly", 0]]),
            way([nil]),
            way(nil),
            way(List.duplicate([1, 0], 7)),
            way([], [99, 0]),
            way([], "there"),
            %{"move" => []},
            %{}
          ] do
        assert_raise ArgumentError, fn -> play(state, %{1 => plan}) end
      end

      assert_raise ArgumentError, fn -> play(state, %{99 => way([])}) end
    end
  end

  describe "plan/3" do
    test "refuses a draft with a reason" do
      state = start(["1....#.", "..o..#.", "..............................", "######", "2....."], @people)
      refused = fn move, aim -> Sim.plan(state, 1, draft(move, aim)) end

      assert refused.([99, 0], nil) == {:error, :outside_map}
      assert refused.([2, 1], nil) == {:error, :not_walkable}
      assert refused.([0, 4], nil) == {:error, :no_path}
      assert refused.(nil, [99, 0]) == {:error, :outside_map}
      assert refused.(nil, [0, 0]) == {:error, :own_tile}
      assert refused.([3, 0], [3, 0]) == {:error, :own_tile}
      # The live range of an SMG is 10, and it counts from where the move ends.
      assert refused.(nil, [11, 2]) == {:error, :out_of_range}
      assert {:ok, _} = refused.([3, 2], [11, 2])
      # A wall or a low cover can be aimed at.
      assert {:ok, _} = refused.(nil, [5, 0])

      for {move, aim} <- [{"there", nil}, {[1], nil}, {["1", 0], nil}, {nil, [1, 0, 0]}, {nil, 3}] do
        assert refused.(move, aim) == {:error, :invalid_draft}
      end

      for draft <- [%{}, nil, %{"move" => nil}, %{"orders" => [], "hold" => false}] do
        assert Sim.plan(state, 1, draft) == {:error, :invalid_draft}
      end

      assert Sim.plan(state, 99, draft(nil)) == {:error, :no_such_character}
    end

    test "goes around those in sight, and through if there is no other way" do
      around = start(["1.3..", "....."], %{1 => :a, 3 => :b})
      refute [2, 0] in preview!(around, 1, [4, 0]).move.path

      through = start(["1.3.."], %{1 => :a, 3 => :b})
      assert preview!(through, 1, [4, 0]).end.tile == [4, 0]
    end

    test "a plan is the same after a round trip through JSON, and everything encodes" do
      state = start(@open, @people)
      {:ok, %{plan: plan, preview: preview}} = Sim.plan(state, 1, draft([3, 3], [5, 0]))
      assert plan |> Jason.encode!() |> Jason.decode!() == plan
      assert Jason.encode!(preview)
    end

    test "says what the gun of the character is" do
      state = start(@open, @people, guns: %{1 => "rifle"})

      assert preview!(state, 1, nil).gun ==
               %{id: "rifle", name: "Rifle", cone: "narrow", range: 16, arm: 2, cycle: 2, damage: 50, loud: 20}
    end

    test "the preview is what happens when nothing hidden interferes" do
      :rand.seed(:exsss, 7)
      map = yard01()
      guns = Enum.map(Sim.guns(constants()), & &1.id)

      for seed <- 1..60 do
        roster = [%{id: 1, side: :a, kind: :player, gun: Enum.at(guns, rem(seed, 3))}]
        {:ok, state} = Sim.new(constants(), map, seed, roster)

        Enum.reduce(1..8, state, fn _, state ->
          case Sim.plan(state, 1, random_draft(map)) do
            {:ok, %{plan: plan, preview: preview}} -> check_preview(state, plan, preview)
            {:error, _} -> state
          end
        end)
      end
    end

    defp check_preview(state, plan, preview) do
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan})
      steps = Sim.trace_view(state, trace, :a)
      own = Enum.map(steps, &hd(&1.own))

      for key <- [:tile, :facing], do: assert(Enum.map(own, & &1[key]) == Enum.map(preview.steps, & &1[key]))
      assert Enum.map(own, & &1.did) == Enum.map(preview.steps, & &1.action)
      assert Enum.flat_map(own, & &1.path) == if(preview.move, do: preview.move.path, else: [])

      for {%{cone: cone, did: did}, number} <- Enum.with_index(own, 1) do
        assert cone != nil == did in ["arm", "armed"]

        if cone do
          assert Map.take(cone, [:target, :tiles]) == Map.take(preview.cone, [:target, :tiles])
          assert {cone.armed, cone.progress == 1} == {did == "armed", number >= preview.cone.from_step - 1}
        end

        assert did == "armed" == (preview.cone != nil and number >= preview.cone.from_step)
      end

      view = Sim.view(after_turn, :a)
      [%{tile: tile, facing: facing, cone: cone}] = view.own
      assert {tile, facing} == {preview.end.tile, preview.end.facing}
      assert view.visible == preview.end.sees

      assert Enum.map(preview.end.chances, fn [x, y, _] -> [x, y] end) ==
               if(preview.cone, do: preview.cone.tiles, else: [])

      if preview.cone,
        do: assert(Map.take(cone, [:target, :tiles]) == Map.take(preview.cone, [:target, :tiles])),
        else: assert(cone == nil)

      after_turn
    end
  end

  describe "outcome/1" do
    test "is won by the last side alive, and a draw when nobody is" do
      state = start(["1...2"], @people, constants: certain(health: 20))
      assert Sim.outcome(state) == :running

      won = play(state, %{1 => plan!(state, 1, nil, [4, 0])})
      assert Sim.outcome(won) == {:won, :a}

      draw = play(state, %{1 => plan!(state, 1, nil, [4, 0]), 2 => plan!(state, 2, nil, [0, 0])})
      assert Sim.outcome(draw) == :draw
      assert Sim.plan(draw, 1, draft(nil)) == {:error, :dead}
      assert Sim.outcome(play(draw)) == :draw
    end
  end

  describe "determinism" do
    test "the same seed and plans give the same hashes, also from plans that were stored" do
      for map <- [yard01(), office01()] do
        {hashes, record} = play_match(map, 3, 12)
        assert hashes == Enum.uniq(hashes)
        assert {^hashes, _} = play_match(map, 3, 12)

        {:ok, state} = Sim.new(constants(), map, 3, full_roster())
        record = record |> Jason.encode!() |> Jason.decode!()

        {replayed, _} =
          Enum.map_reduce(record, state, fn plans, state ->
            state = play(state, Map.new(plans, fn {id, plan} -> {String.to_integer(id), plan} end))
            {Sim.hash(state), state}
          end)

        assert replayed == hashes
      end
    end

    test "the hash covers the generator" do
      {:ok, one} = Sim.new(constants(), yard01(), 1, full_roster())
      {:ok, other} = Sim.new(constants(), yard01(), 2, full_roster())
      assert Sim.hash(one) != Sim.hash(other)
    end
  end

  defp play_match(map, seed, turns) do
    :rand.seed(:exsss, seed)
    {:ok, state} = Sim.new(constants(), map, seed, full_roster())

    {played, _} =
      Enum.map_reduce(1..turns, {state, %{}}, fn _, {state, memories} ->
        {plans, memories} = random_plans(state, memories)
        state = play(state, plans)
        {{Sim.hash(state), plans}, {state, memories}}
      end)

    Enum.unzip(played)
  end
end
