defmodule Tactics.Sim.PerceptTest do
  # Hostiles plan from a percept and their memory of earlier ones alone, so what is not in a
  # percept cannot be in a plan.
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Knowledge

  @kinds [:sentry, :patrol, :hunter]
  # Shots are heard nowhere, unless a test says how far.
  defp certain_and_loud(loud) do
    guns = guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => loud})
    certain(health: 50, sight_arc_deg: 180, guns: guns)
  end

  # Plays the same turns with and without `others`, whom hostile 2 never gets to see or hear, and
  # compares what it plans from and what it plans. Returns the state with the others.
  defp assert_unaware(rows, people, others, turns, loud \\ 0) do
    [with_others, without] =
      for people <- [Map.merge(people, others), people], do: start(rows, people, constants: certain_and_loud(loud))

    {with_others, _, _} =
      Enum.reduce(turns, {with_others, without, nil}, fn plans, {with_others, without, memory} ->
        assert Knowledge.percept(with_others, 2) == Knowledge.percept(without, 2)
        {plan, next} = Sim.hostile_plan(with_others, 2, memory)
        assert {plan, next} == Sim.hostile_plan(without, 2, memory)

        known = Map.drop(plans, Map.keys(others))
        {play(with_others, Map.put(plans, 2, plan)), play(without, Map.put(known, 2, plan)), next}
      end)

    with_others
  end

  test "a hostile learns nothing of enemies, doors, bodies, and other hostiles behind a wall" do
    rows = [
      "2......#3....",
      ".......#.+.1.",
      ".......#4....",
      "######.######",
      ".6..........."
    ]

    # 1 opens the door and shoots 4, in front of 3, which sees both. 6 is hidden at first, and
    # walks past the gap to the room of 2.
    turns = [
      %{1 => way([[-1, 0], [-1, 0], [-1, 1]], [8, 2])},
      %{6 => way(List.duplicate([1, 0], 6))},
      %{1 => way([[0, -1], [-1, 0]])},
      %{6 => way(List.duplicate([1, 0], 4))},
      %{},
      %{}
    ]

    for kind <- @kinds do
      people = %{2 => {kind, facing: [1, 1], route: [[0, 0], [6, 0], [6, 2], [0, 2]]}, 6 => :a}
      others = %{1 => :b, 3 => {:sentry, facing: [0, 1]}, 4 => {:sentry, facing: [1, 0]}}
      state = assert_unaware(rows, people, others, turns)

      # There was something to learn.
      assert MapSet.member?(state.open, {9, 1})
      assert health(state, 4) == 0
      assert is_map_key(Knowledge.percept(state, 3).sightings, 1)
    end
  end

  test "a hostile learns nothing of whoever is in the open behind its back" do
    rows = [".......", "3.1.2..", "4......"]

    for kind <- @kinds do
      people = %{2 => {kind, facing: [1, 0], route: [[4, 1], [6, 1]]}}
      others = %{1 => :a, 3 => {:sentry, facing: [1, 0]}, 4 => :b}
      state = assert_unaware(rows, people, others, [%{}])
      # The other hostile does see them, and says nothing.
      assert is_map_key(Knowledge.percept(state, 3).sightings, 1)
    end
  end

  test "what a hostile sees of others is where they stand, and nothing of what they know" do
    rows = ["2....", "###..", "1.3.."]
    people = %{1 => :a, 2 => {:sentry, facing: [1, 0]}, 3 => {:hunter, facing: [-1, 0]}}
    state = start(rows, people, constants: certain_and_loud(0))
    # 3 comes into the sight of 2 with an enemy on its mind.
    state = play(state, %{3 => way([[1, -1], [1, -1]])})
    assert %{enemies: [], sightings: sightings, occupied: occupied} = Knowledge.percept(state, 2)
    assert {sightings, occupied} == {%{}, MapSet.new([{4, 0}])}
    assert %{1 => %{tile: {0, 2}}} = Knowledge.percept(state, 3).sightings
  end

  describe "a shot behind a wall" do
    @rows ["2.......", "########", "....1..3"]

    # 4.47 tiles away.
    setup do
      %{others: %{1 => :a, 3 => :b}, turns: [%{1 => way([], [7, 2])}, %{}, %{}, %{}]}
    end

    test "changes nothing for a hostile that is further away than the gun is loud", context do
      for kind <- @kinds do
        state = assert_unaware(@rows, %{2 => {kind, facing: [1, 0]}}, context.others, context.turns, 4)
        assert health(state, 3) == 0
      end
    end

    test "tells a hostile within earshot the tile and the step, and nothing else", context do
      for kind <- @kinds do
        people = Map.put(context.others, 2, {kind, facing: [1, 0]})
        state = start(@rows, people, constants: certain_and_loud(5))
        state = play(state, hd(context.turns))
        # The second shot kills.
        assert %{heard: heard, sightings: sightings, enemies: []} = Knowledge.percept(state, 2)
        assert {heard, sightings} == {[%{tile: {4, 2}, turn: 1, step: 2}, %{tile: {4, 2}, turn: 1, step: 3}], %{}}
        # It is gone a turn later.
        assert Knowledge.percept(play(state), 2).heard == []
      end
    end
  end

  # Against what each hostile has had in its own sight, worked out from the truth.
  test "every field is what the hostile itself sees, saw, or is, over many random matches" do
    :rand.seed(:exsss, 5)

    checked =
      for seed <- 1..24, reduce: %{enemies: 0, sightings: 0, heard: 0, open: 0, panes: 0, others: 0, unseen: 0} do
        checked ->
          {:ok, state} = Sim.new(constants(), if(rem(seed, 2) == 0, do: yard01(), else: office01()), seed, full_roster())
          hostiles = for {id, %{side: :hostile}} <- state.characters, do: id
          nothing = Map.new(hostiles, &{&1, %{open: MapSet.new(), seen: MapSet.new(), heard: []}})

          {_, _, _, checked} =
            Enum.reduce(1..10, {state, %{}, nothing, checked}, fn _, {state, memories, history, checked} ->
              now = %{characters: state.characters, open: state.open, step: 0, deaths: [], shots: []}
              history = remember(history, state, now)
              alive = Enum.filter(hostiles, &(health(state, &1) > 0))
              checked = Enum.reduce(alive, checked, &check_percept(state, &1, history[&1], &2))

              {plans, memories} = random_plans(state, memories)
              %{state: after_turn, trace: trace} = Sim.resolve(state, plans)
              history = Enum.reduce(trace, history, &remember(&2, state, &1))
              history = Map.new(history, fn {id, known} -> {id, %{known | heard: heard_by(id, state, trace)}} end)
              {after_turn, memories, history, checked}
            end)

          checked
      end

    # The matches were worth looking at.
    for {what, count} <- checked, do: assert({what, count > 50} == {what, true})
  end

  # Who died in the step still saw in it.
  defp remember(history, state, step) do
    Map.new(history, fn {id, known} ->
      eye = step.characters[id]
      {id, if(eye.health > 0 or id in step.deaths, do: take_in(known, state, step, eye), else: known)}
    end)
  end

  defp take_in(known, state, step, eye) do
    seen = for other <- in_sight(state, step, eye), do: {other.id, other.tile, other.facing, state.turn, step.step}
    open = panes_learned(state, step, [eye])
    %{known | open: MapSet.union(known.open, open), seen: MapSet.union(known.seen, MapSet.new(seen))}
  end

  # In the turn just played, for as long as it lived.
  defp heard_by(id, state, trace) do
    for step <- trace,
        eye = step.characters[id],
        eye.health > 0 or id in step.deaths,
        tile <- unseen_shots(state, step, [eye]),
        do: %{tile: tile, turn: state.turn, step: step.step}
  end

  defp in_sight(state, step, eye) do
    for {id, other} <- step.characters,
        id != eye.id,
        other.health > 0 or id in step.deaths,
        looks_at?(state, step.open, eye, other.tile),
        do: other
  end

  defp check_percept(state, id, history, checked) do
    percept = Knowledge.percept(state, id)
    self = state.characters[id]
    others = in_sight(state, %{characters: state.characters, open: state.open, deaths: []}, self)
    enemies = Enum.filter(others, &(&1.side != :hostile))

    # A new field has to be checked here too.
    assert percept |> Map.from_struct() |> Map.keys() |> Enum.sort() ==
             [:board, :constants, :enemies, :gun, :heard, :mates, :occupied, :open, :self, :sightings, :turn]

    assert {percept.self, percept.turn, percept.constants} == {self, state.turn, state.constants}
    assert percept.gun == state.constants.guns[self.gun]
    assert {percept.board.starts, percept.board.posts, percept.board.digest} == {%{a: [], b: []}, [], ""}
    assert percept.enemies == enemies |> Enum.sort_by(& &1.id) |> Enum.map(&Map.take(&1, [:id, :tile]))
    assert percept.occupied == MapSet.new(others, & &1.tile)
    assert percept.open == history.open
    assert percept.heard == history.heard
    assert percept.mates == []

    for {enemy, sighting} <- percept.sightings do
      # The last turn is looked at again as this one begins.
      assert {enemy, sighting.tile, sighting.facing, sighting.turn, sighting.step} in history.seen or
               {enemy, sighting.tile, sighting.facing, sighting.turn + 1, 0} in history.seen
    end

    living = Enum.count(state.characters, fn {_, character} -> character.health > 0 end)

    %{
      enemies: checked.enemies + length(enemies),
      sightings: checked.sightings + map_size(percept.sightings),
      heard: checked.heard + length(percept.heard),
      open: checked.open + MapSet.size(percept.open),
      panes: checked.panes + Enum.count(percept.open, &(&1 in state.board.panes)),
      others: checked.others + length(others) - length(enemies),
      unseen: checked.unseen + living - length(others) - 1
    }
  end
end
