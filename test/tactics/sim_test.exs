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

  describe "load_map/2" do
    setup do
      types = File.read!("priv/types.json")
      %{map: "priv/maps/yard01.json" |> File.read!() |> Jason.decode!(), types: types}
    end

    test "refuses files that are not a map", %{map: map, types: types} do
      load = fn changes -> map |> Map.merge(changes) |> Jason.encode!() |> Sim.load_map(types) end
      start = fn place -> %{"starts" => %{"a" => [place], "b" => []}} end

      assert {:ok, _} = load.(%{})
      assert Sim.load_map("{", types) == {:error, :invalid_json}
      assert Sim.load_map("{}", types) == {:error, :invalid_map}
      assert load.(%{"levels" => [["..", "."]]}) == {:error, :invalid_levels}
      assert load.(%{"levels" => map["levels"] ++ map["levels"]}) == {:error, :invalid_levels}
      assert load.(%{"levels" => [["?"]]}) == {:error, :unknown_tile}
      assert load.(%{"palette" => %{"." => %{"terrain" => "lava", "object" => nil}}}) == {:error, :invalid_palette}
      assert load.(%{"palette" => %{"." => %{"terrain" => "wall", "object" => nil}}}) == {:error, :invalid_palette}
      assert load.(start.(%{"tile" => [0, 0], "facing" => [1, 0]})) == {:error, :invalid_starts}
      assert load.(start.(%{"tile" => [2, 11], "facing" => [0, 0]})) == {:error, :invalid_starts}
      assert load.(start.(%{"tile" => [2, 11]})) == {:error, :invalid_starts}
      assert load.(%{"posts" => Enum.take(map["posts"], 7)}) == {:error, :too_few_posts}
      assert load.(%{"posts" => [%{} | map["posts"]]}) == {:error, :invalid_posts}
      assert load.(%{"posts" => [hd(map["posts"]) | map["posts"]]}) == {:error, :tile_used_twice}
    end

    test "refuses types that are not complete", %{map: map, types: types} do
      types = Jason.decode!(types)
      load = fn types -> Sim.load_map(Jason.encode!(map), Jason.encode!(types)) end

      assert load.(%{}) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["wall"]["colour"], "grey")) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["wall"]["see"], nil)) == {:error, :invalid_types}
      assert load.(put_in(types["objects"]["floor"], types["terrains"]["floor"])) == {:error, :invalid_types}
    end

    test "gives a map whose rules follow from the properties alone", %{map: map, types: types} do
      # The same layout under other characters and other names.
      rename = fn text ->
        Enum.reduce([{"#", "W"}, {"+", "D"}, {"o", "l"}], text, fn {from, to}, text -> String.replace(text, from, to) end)
      end

      entry = &%{"terrain" => "grass", "object" => &1}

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

      {:ok, renamed} = Sim.load_map(Jason.encode!(renamed), Jason.encode!(renamed_types))
      hash = fn map -> constants() |> Sim.new(map, 1, full_roster()) |> elem(1) |> Sim.hash() end
      assert hash.(renamed) == hash.(yard01())
    end

    test "is shown with its levels, palette, and types" do
      {:ok, state} = Sim.new(constants(), yard01(), 1, full_roster())
      assert %{width: 36, height: 24, levels: [rows], palette: palette, types: types} = Sim.view(state, :a).map
      assert length(rows) == 24
      assert palette["#"] == %{terrain: "floor", object: "wall"}
      assert palette["."] == %{terrain: "floor", object: nil}

      for {_, type} <- types do
        assert type |> Map.keys() |> Enum.sort() == [:colour, :cover, :height, :see, :walk]
      end

      assert Map.new(types, fn {id, type} -> {id, type.height} end) ==
               %{"floor" => 0, "low_cover" => 2, "wall" => 4, "door" => 4}
    end
  end

  describe "new/4" do
    test "refuses constants that are missing, unknown, or make no sense" do
      new = &Sim.new(&1, yard01(), 1, full_roster())

      assert {:ok, _} = new.(constants())
      assert new.(Keyword.delete(constants(), :health)) == {:error, {:missing_constants, [:health]}}
      assert new.(constants(team_size: 4)) == {:error, {:unknown_constants, [:team_size]}}
      assert new.(constants(health: 99.5)) == {:error, {:invalid_constant, :health}}
      assert new.(constants(cone_wide_setup: 9)) == {:error, {:invalid_constant, :cone_wide_setup}}
      assert new.(constants(cone_wide_setup: 8)) == {:error, {:invalid_constant, :cone_wide_setup}}
      assert new.(constants(sight_arc_deg: 120)) == {:error, {:invalid_constant, :sight_arc_deg}}
    end

    test "refuses a roster that does not fit" do
      new = &Sim.new(constants(), yard01(), 1, &1)
      player = %{id: 1, side: :a, kind: :player}

      assert new.([player, player]) == {:error, :invalid_roster}
      assert new.([%{player | kind: :sentry}]) == {:error, :invalid_roster}
      assert new.(for id <- 1..5, do: %{player | id: id}) == {:error, :too_many_characters}
    end
  end

  describe "points and steps" do
    test "a move takes a step and a point, in any of 8 directions" do
      state = start(["...", ".1.", "...", "###", "2.."], @people)

      for dx <- -1..1, dy <- -1..1, {dx, dy} != {0, 0} do
        %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => steps([["move", [dx, dy]]])})
        assert tile(after_turn, 1) == [1 + dx, 1 + dy]
        assert hd(trace).characters[1].points == 7
      end
    end

    test "nobody moves diagonally between two blocked tiles" do
      state = start(["1#.", "o..", "###", "2.."], @people)
      assert state |> play(%{1 => steps([["move", [1, 1]]])}) |> tile(1) == [0, 0]

      state = start(["1#.", "...", "###", "2.."], @people)
      assert state |> play(%{1 => steps([["move", [1, 1]]])}) |> tile(1) == [1, 1]
    end

    test "walls, low cover, and the edge of the map stop a move, which is paid for" do
      state = start(["#1o", "###", "2.."], @people)

      for direction <- [[-1, 0], [1, 0], [0, -1]] do
        [step | _] = Sim.resolve(state, %{1 => steps([["move", direction]])}).trace
        assert %{tile: {1, 0}, points: 7} = step.characters[1]
        assert step.moves[1].stopped
      end
    end

    test "unspent points are banked, up to the cap, in place of what was banked" do
      state = start(@open, @people)

      state = play(state, %{1 => plan!(state, 1, [["go", [6, 0]]])})
      assert bank(state, 1) == 2
      assert bank(state, 2) == 4

      state = play(state, %{1 => steps(List.duplicate(["shot", [9, 3]], 7))})
      assert bank(state, 1) == 1

      state = play(state, %{1 => steps(List.duplicate(["shot", [9, 3]], 8))})
      assert bank(state, 1) == 0
    end

    test "the first steps of a walk cover two tiles while banked points last" do
      state = start([".1...............", "#################", "2................"], @people)
      assert preview!(state, 1, [["go", [16, 0]]]).end.tile == [9, 0]

      assert_raise ArgumentError, ~r/not_enough_points/, fn ->
        play(state, %{1 => steps([["sprint", [[1, 0], [1, 0]]]])})
      end

      state = play(state)
      plan = plan!(state, 1, [["go", [16, 0]]])
      %{state: state, trace: trace} = Sim.resolve(state, %{1 => plan})
      assert Enum.map(way(trace, 1), &hd/1) == [3, 5, 7, 9, 10, 11, 12, 13]
      assert Enum.map(trace, & &1.characters[1].bank) == [3, 2, 1, 0, 0, 0, 0, 0]
      assert bank(state, 1) == 0
    end

    # What each step of the orders does, with the bank after it. Waits that fill up are left out.
    defp spending(state, orders) do
      for %{order: order, action: action, bank: bank} <- preview!(state, 1, orders).steps,
          order != nil,
          do: {action, bank}
    end

    test "a step that covers one tile leaves the bank for the steps after it" do
      state = @open |> start(@people) |> play()

      assert spending(state, [["go", [1, 0]], ["go", [4, 0]]]) == [{"move", 4}, {"sprint", 3}, {"move", 3}]
      assert spending(state, [["shot", [5, 0]], ["wait"], ["go", [2, 0]]]) == [{"shot", 4}, {"wait", 4}, {"sprint", 3}]
      # A bank that is left is replaced, not added to.
      assert preview!(state, 1, [["go", [1, 0]]]).banks == 4
    end

    test "a step that opens a door, and the one up to it, take nothing from the bank" do
      state = ["1.+...", "######", "2....."] |> start(@people) |> play()

      assert spending(state, [["go", [5, 0]]]) == [{"move", 4}, {"open", 4}, {"sprint", 3}, {"sprint", 2}]
    end

    test "there is no order to sprint, whatever is banked" do
      state = @open |> start(@people) |> play()
      assert Sim.plan(state, 1, draft([["sprint", [4, 0]]])) == {:error, :invalid_draft}
      assert Sim.plan(state, 1, draft([["sprint", [0, 0]]])) == {:error, :invalid_draft}
    end

    test "a cone takes as many steps and points as its width" do
      state = start(@open, @people)

      for {width, setup} <- [{"narrow", 1}, {"medium", 2}, {"wide", 3}] do
        plan = plan!(state, 1, [["overwatch", [5, 0], width]])
        %{state: state, trace: trace} = Sim.resolve(state, %{1 => plan})
        assert Enum.find_index(trace, &(&1.characters[1].cone != nil)) == setup
        assert List.last(trace).characters[1].points == 8 - setup
        assert state.characters[1].cone.width == width
      end
    end

    test "plans that break the rules raise" do
      state = start(@open, @people)

      for plan <- [
            steps([["move", [2, 0]]]),
            steps([["move", [0, 0]]]),
            steps([["fly", [1, 0]]]),
            steps([["shot", [99, 0]]]),
            steps([["face", [99, 0]]]),
            steps([["face", nil]]),
            steps([["overwatch", [5, 0], "medium", 1]]),
            steps([["overwatch", [5, 0], "medium", 2]]),
            steps([["overwatch", [5, 0], "medium", 1], ["overwatch", [6, 0], "medium", 2]]),
            steps([], hold: true),
            %{"hold" => false, "steps" => []},
            %{}
          ] do
        assert_raise ArgumentError, fn -> play(state, %{1 => plan}) end
      end

      assert_raise ArgumentError, fn -> play(state, %{99 => steps([])}) end
    end
  end

  describe "holding a cone" do
    setup do
      state = start(@open, @people)
      %{state: play(state, %{1 => plan!(state, 1, [["overwatch", [5, 0], "medium"]])})}
    end

    test "costs the upkeep and keeps the cone up from step 1", %{state: state} do
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, [], hold: true)})
      assert Enum.all?(trace, & &1.characters[1].cone)
      assert bank(after_turn, 1) == 2
    end

    test "is what an empty or a missing plan does", %{state: state} do
      assert Sim.empty_plan(state, 1)["hold"]
      assert Sim.hash(play(state)) == Sim.hash(play(state, %{1 => plan!(state, 1, [], hold: true)}))
    end

    test "a cone that is not held is down from step 1, and costs nothing", %{state: state} do
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, [])})
      refute Enum.any?(trace, & &1.characters[1].cone)
      assert bank(after_turn, 1) == 4
    end

    test "any action but waiting takes the cone down", %{state: state} do
      for action <- [["move", [1, 0]], ["shot", [5, 0]], ["face", [5, 0]], ["overwatch", [0, 3], "narrow", 1]] do
        trace = Sim.resolve(state, %{1 => steps([["wait"], action], hold: true)}).trace
        assert [%{}, nil | _] = Enum.map(trace, & &1.characters[1].cone)
      end
    end

    test "a draft that begins with an action holds nothing, and has all its points", %{state: state} do
      for order <- [
            ["go", [3, 0]],
            ["shot", [5, 0]],
            ["face", [5, 0]],
            ["overwatch", [0, 3], "wide"]
          ],
          orders <- [[order], [["go", [0, 0]], order]] do
        {:ok, planned} = Sim.plan(state, 1, draft(orders, hold: true))
        assert %{plan: %{"hold" => false}, preview: %{upkeep: 0, start: %{points: 8}}} = planned
        assert {:ok, planned} == Sim.plan(state, 1, draft(orders))
      end
    end

    test "a draft that begins with a wait pays the upkeep", %{state: state} do
      for orders <- [[["wait"], ["go", [1, 0]]], [["go", [0, 0]], ["wait"]], [["go", [0, 0]]]] do
        {:ok, planned} = Sim.plan(state, 1, draft(orders, hold: true))
        assert %{plan: %{"hold" => true}, preview: %{upkeep: 6, start: %{points: 2}}} = planned
        assert [%{from_step: 1} | _] = planned.preview.cones
      end
    end

    test "a stored plan that holds but begins with an action pays nothing, and drops the cone", %{state: state} do
      moves = List.duplicate(["move", [1, 0]], 5)
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => steps(moves, hold: true)})
      refute Enum.any?(trace, & &1.characters[1].cone)
      assert hd(trace).characters[1].points == 7
      assert tile(after_turn, 1) == [5, 0]
      assert bank(after_turn, 1) == 3
    end

    test "is refused without a cone, or without the points" do
      state = start(@open, @people, constants: [cone_wide_upkeep: 9])
      assert Sim.plan(state, 1, draft([], hold: true)) == {:error, :no_cone}

      state = play(state, %{1 => plan!(state, 1, [["overwatch", [5, 0], "wide"]])})
      assert Sim.plan(state, 1, draft([], hold: true)) == {:error, :not_enough_points}
      refute Sim.empty_plan(state, 1)["hold"]
      assert play(state).characters[1].cone == nil
      assert {:ok, _} = Sim.plan(state, 1, draft([["go", [1, 0]]], hold: true))
    end
  end

  describe "plan/3" do
    test "refuses a draft with a reason" do
      state = start(["1....#.", "..o..#.", "..............................", "######", "2....."], @people)
      refused = fn orders -> Sim.plan(state, 1, draft(orders)) end

      assert refused.([["go", [99, 0]]]) == {:error, :outside_map}
      assert refused.([["go", [2, 1]]]) == {:error, :not_walkable}
      assert refused.([["go", [0, 4]]]) == {:error, :no_path}
      assert refused.([["shot", [0, 0]]]) == {:error, :own_tile}
      assert refused.([["overwatch", [0, 0], "wide"]]) == {:error, :own_tile}
      assert refused.([["shot", [15, 2]]]) == {:error, :out_of_range}
      assert refused.(List.duplicate(["wait"], 9)) == {:error, :no_steps_left}
      assert refused.(List.duplicate(["wait"], 6) ++ [["overwatch", [1, 0], "wide"]]) == {:error, :no_steps_left}

      for orders <- [[["go"]], [["overwatch", [1, 0], "huge"]], [["go", ["1", 0]]], ["wait"], nil] do
        assert refused.(orders) == {:error, :invalid_draft}
      end

      assert Sim.plan(state, 1, %{}) == {:error, :invalid_draft}
      assert Sim.plan(state, 99, draft([])) == {:error, :no_such_character}

      held = play(state, %{1 => plan!(state, 1, [["overwatch", [4, 0], "wide"]])})
      orders = [["wait"], ["shot", [4, 0]], ["shot", [4, 0]]]
      assert Sim.plan(held, 1, draft(orders, hold: true)) == {:error, :not_enough_points}
    end

    test "walks as far as the steps allow, and says so" do
      state = start(@open, @people)
      assert %{orders: [%{steps: 8, complete: false}], end: %{tile: [8, 0]}} = preview!(state, 1, [["go", [9, 0]]])

      assert %{orders: [%{steps: 3, complete: true}, %{steps: 0, complete: true}], end: %{tile: [3, 3]}} =
               preview!(state, 1, [["go", [3, 3]], ["go", [3, 3]]])
    end

    test "goes around those in sight, and through if there is no other way" do
      around = start(["1.3..", "....."], %{1 => :a, 3 => :b})
      refute [2, 0] in Enum.map(preview!(around, 1, [["go", [4, 0]]]).steps, & &1.tile)

      through = start(["1.3.."], %{1 => :a, 3 => :b})
      assert preview!(through, 1, [["go", [4, 0]]]).end.tile == [4, 0]
    end

    test "a plan is the same after a round trip through JSON, and everything encodes" do
      state = start(@open, @people)
      orders = [["overwatch", [5, 0], "narrow"], ["wait"], ["shot", [5, 0]], ["go", [3, 3]]]
      {:ok, %{plan: plan, preview: preview}} = Sim.plan(state, 1, draft(orders))
      assert plan |> Jason.encode!() |> Jason.decode!() == plan
      assert Jason.encode!(preview)
    end

    test "the preview is what happens when nothing hidden interferes" do
      :rand.seed(:exsss, 7)
      map = yard01()

      for seed <- 1..60 do
        {:ok, state} = Sim.new(constants(), map, seed, [%{id: 1, side: :a, kind: :player}])

        Enum.reduce(1..6, state, fn _, state ->
          hold = state.characters[1].cone != nil and :rand.uniform(2) == 1

          case Sim.plan(state, 1, draft(random_orders(map), hold: hold)) do
            {:ok, %{plan: plan, preview: preview}} ->
              %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan})
              steps = Sim.trace_view(state, trace, :a)
              own = Enum.map(steps, &hd(&1.own))

              for key <- [:tile, :facing, :path, :points, :bank] do
                assert Enum.map(own, & &1[key]) == Enum.map(preview.steps, & &1[key])
              end

              for {step, number} <- Enum.with_index(own, 1) do
                cone = Enum.find(preview.cones, &(number >= &1.from_step and number <= (&1.to_step || 8)))
                assert step.cone == (cone && Map.take(cone, [:target, :width, :tiles]))
              end

              view = Sim.view(after_turn, :a)
              [%{tile: tile, facing: facing, bank: bank, cone: cone}] = view.own
              assert {tile, facing, bank} == {preview.end.tile, preview.end.facing, preview.banks}
              assert view.visible == preview.end.sees
              assert cone != nil == Enum.any?(preview.cones, &(&1.to_step == nil))
              after_turn

            {:error, _} ->
              state
          end
        end)
      end
    end
  end

  describe "outcome/1" do
    test "is won by the last side alive, and a draw when nobody is" do
      state = start(["1...2"], @people, constants: certain(health: 40))
      assert Sim.outcome(state) == :running

      won = play(state, %{1 => steps([["shot", [4, 0]]])})
      assert Sim.outcome(won) == {:won, :a}

      draw = play(state, %{1 => steps([["shot", [4, 0]]]), 2 => steps([["shot", [0, 0]]])})
      assert Sim.outcome(draw) == :draw
      assert Sim.plan(draw, 1, draft([])) == {:error, :dead}
      assert Sim.outcome(play(draw)) == :draw
    end
  end

  describe "determinism" do
    test "the same seed and plans give the same hashes, also from plans that were stored" do
      {hashes, record} = play_match(3, 12)
      assert hashes == Enum.uniq(hashes)
      assert {^hashes, _} = play_match(3, 12)

      {:ok, state} = Sim.new(constants(), yard01(), 3, full_roster())
      record = record |> Jason.encode!() |> Jason.decode!()

      {replayed, _} =
        Enum.map_reduce(record, state, fn plans, state ->
          state = play(state, Map.new(plans, fn {id, plan} -> {String.to_integer(id), plan} end))
          {Sim.hash(state), state}
        end)

      assert replayed == hashes
    end

    test "the hash covers the generator" do
      {:ok, one} = Sim.new(constants(), yard01(), 1, full_roster())
      {:ok, other} = Sim.new(constants(), yard01(), 2, full_roster())
      assert Sim.hash(one) != Sim.hash(other)
    end
  end

  defp play_match(seed, turns) do
    :rand.seed(:exsss, seed)
    {:ok, state} = Sim.new(constants(), yard01(), seed, full_roster())

    {played, _} =
      Enum.map_reduce(1..turns, {state, %{}}, fn _, {state, memories} ->
        {plans, memories} = random_plans(state, memories)
        state = play(state, plans)
        {{Sim.hash(state), plans}, {state, memories}}
      end)

    Enum.unzip(played)
  end
end
