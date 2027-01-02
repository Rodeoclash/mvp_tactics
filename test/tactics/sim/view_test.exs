defmodule Tactics.Sim.ViewTest do
  use ExUnit.Case, async: true

  import Tactics.SimHelpers

  alias Tactics.Sim
  alias Tactics.Sim.Board

  describe "what a squad remembers" do
    # Player 1 sees the lower lane through two gaps, and not the tile between them.
    @lanes ["...1...", "##.#.##", "2......"]

    setup do
      state = start(@lanes, %{1 => :a, 2 => :b})
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{2 => way(List.duplicate([1, 0], 6))})
      %{before: state, trace: trace, state: after_turn}
    end

    test "a ghost where an enemy was seen last, and its way in pieces", %{state: state} do
      view = Sim.view(state, :a)
      assert view.enemies == []
      assert view.ghosts == [%{id: 2, kind: :player, side: :b, tile: [5, 2], facing: [1, 0], gun: "smg", turn: 1}]
      assert view.trails == [%{id: 2, side: :b, pieces: [[[1, 2], [2, 2]], [[4, 2], [5, 2]]]}]
    end

    test "an enemy is in the playback only for the steps in which it was in sight", context do
      steps = Sim.trace_view(context.before, context.trace, :a)
      seen = Enum.map(steps, fn step -> Enum.map(step.enemies, &{&1.from, &1.tile}) end)

      assert seen == [[{nil, [1, 2]}], [{[1, 2], [2, 2]}], [], [{nil, [4, 2]}], [{[4, 2], [5, 2]}], [], [], []]
      assert steps |> Enum.map(fn step -> Enum.map(step.ghosts, & &1.tile) end) |> Enum.at(2) == [[2, 2]]
    end

    test "a ghost goes once its tile is seen without the enemy in a later turn", %{state: state} do
      view = state |> play() |> Sim.view(:a)
      assert view.ghosts == []
      assert view.trails == []
    end

    test "a ghost out of sight stays" do
      state = start(["1.....2", ".######"], %{1 => :a, 2 => :b}, facing: %{2 => [0, -1]})
      # Who turns when nobody sees it any more keeps the facing that was seen.
      state = play(state, %{1 => way([[0, 1]]), 2 => way([], [0, 0])})
      assert facing(state, 2) == [-1, 0]
      ghost = %{id: 2, kind: :player, side: :b, tile: [6, 0], facing: [0, -1], gun: "smg", turn: 1}
      assert Sim.view(state, :a).ghosts == [ghost]
      assert state |> play() |> play() |> Sim.view(:a) |> Map.fetch!(:ghosts) == [ghost]
    end
  end

  test "a door is known to be open only once it was seen" do
    state = start(["1.#2+..", "..#####"], %{1 => :a, 2 => :b})
    state = play(state, %{2 => way([[1, 0]])})
    assert Sim.view(state, :a).doors == [%{tile: [4, 0], open: false}]
    assert Sim.view(state, :b).doors == [%{tile: [4, 0], open: true}]
  end

  # An SMG fires first in step 2.
  defp first_shots(state, trace, side), do: Enum.at(Sim.trace_view(state, trace, side), 1).shots

  describe "shots" do
    test "tell nothing of an end that is not seen" do
      people = %{1 => :a, 2 => :b, 3 => :sentry}
      shot = %{2 => way([], [2, 0])}
      opts = [constants: certain()]

      # 1 sees only who is hit.
      state = start(["2.3", "##.", "##1"], people, opts)
      %{trace: trace} = Sim.resolve(state, shot)
      unseen_shooter = %{from: nil, shooter: nil, gun: nil, to: [2, 0], target: 3, hit: true, pct: nil, broke: nil}
      assert first_shots(state, trace, :a) == [unseen_shooter]
      assert [%{from: [0, 0], shooter: 2, gun: "smg", to: [2, 0], pct: 100}] = first_shots(state, trace, :b)

      # 1 sees only who shoots.
      state = start(["2.3", ".##", "1##"], people, opts)
      %{trace: trace} = Sim.resolve(state, shot)
      unseen_target = %{from: [0, 0], shooter: 2, gun: "smg", to: nil, target: nil, hit: nil, pct: nil, broke: nil}
      assert first_shots(state, trace, :a) == [unseen_target]

      # 1 sees neither.
      state = start(["2.3", "###", "1##"], people, opts)
      %{trace: trace} = Sim.resolve(state, shot)
      assert first_shots(state, trace, :a) == []
    end
  end

  describe "a shot that is heard" do
    # 1 sees neither end. It is 2 tiles from 2.
    @wall ["2..3", "####", "1..."]

    defp loud(loud), do: certain(health: 1000, guns: guns(%{"near_pct" => 100, "far_pct" => 100, "loud" => loud}))

    test "is told to a squad within earshot, by its tile alone" do
      people = %{1 => :a, 2 => :b, 3 => :sentry}

      for {loud, heard} <- [{2, true}, {1, false}] do
        state = start(@wall, people, constants: loud(loud))
        %{state: after_turn, trace: trace} = Sim.resolve(state, %{2 => way([], [3, 0])})
        steps = Sim.trace_view(state, trace, :a)
        assert Enum.all?(steps, &match?(%{shots: [], enemies: [], ghosts: []}, &1))
        # The gun fires from step 2 on.
        rings = [[] | List.duplicate(if(heard, do: [%{tile: [0, 0]}], else: []), 7)]
        assert {loud, Enum.map(steps, & &1.heard)} == {loud, rings}

        noises = for step <- 2..8, heard, do: %{tile: [0, 0], turn: 1, step: step}
        assert {loud, Sim.view(after_turn, :a).heard} == {loud, noises}
        # Its own shots are no news to a squad.
        assert Sim.view(after_turn, :b).heard == []
        # They stay for the next turn, and are gone in the one after.
        after_turn = play(after_turn, %{2 => way([[1, 0]])})
        assert {loud, Sim.view(after_turn, :a).heard} == {loud, noises}
        assert Sim.view(play(after_turn), :a).heard == []
      end
    end

    test "is not told for a step in which the squad saw the shooter" do
      # 1 passes the gap through which it sees 2 in step 2 alone.
      rows = ["2...3", "#.###", "#1###", "#.###", "#.###"]
      state = start(rows, %{1 => :a, 2 => :b, 3 => :sentry}, constants: loud(20))
      plans = %{1 => way([[0, 1], [0, -1], [0, 1]]), 2 => way([], [4, 0])}
      %{state: after_turn, trace: trace} = Sim.resolve(state, plans)
      steps = Sim.trace_view(state, trace, :a)
      assert [[], [%{id: 2}], [] | _] = Enum.map(steps, & &1.enemies)
      assert [%{heard: []}, %{heard: [], shots: [%{shooter: 2}]}, %{heard: [%{tile: [0, 0]}], shots: []} | _] = steps
      assert after_turn |> Sim.view(:a) |> Map.fetch!(:heard) |> Enum.map(& &1.step) == Enum.to_list(3..8)
    end

    test "behind the back of whoever it hits tells where it came from" do
      state = start(["1.2....."], %{1 => :a, 2 => :b}, constants: loud(20) ++ [sight_arc_deg: 180])
      %{trace: trace} = Sim.resolve(state, %{1 => way([], [2, 0])})

      assert %{enemies: [], shots: [%{from: nil, shooter: nil}], heard: [%{tile: [0, 0]}]} =
               state |> Sim.trace_view(trace, :b) |> Enum.at(1)
    end
  end

  test "a cone tells how far it has armed" do
    state = start(["1.....", "######", "2....."], %{1 => :a, 2 => :b}, guns: %{1 => "rifle"})
    %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => plan!(state, 1, [5, 0], [0, 0])})
    cones = state |> Sim.trace_view(trace, :a) |> Enum.map(&hd(&1.own).cone)
    assert Enum.take(cones, 5) == List.duplicate(nil, 5)
    told = for cone <- Enum.drop(cones, 5), do: {cone.armed, cone.progress}
    assert told == [{false, 0.5}, {false, 1.0}, {true, 1.0}]
    assert [%{cone: %{armed: true, progress: 1.0}}] = Sim.view(after_turn, :a).own

    short =
      start(["1.....", "######", "2....."], %{1 => :a, 2 => :b}, guns: %{1 => "rifle"}, constants: [steps_per_turn: 1])

    begun = play(short, %{1 => way([], [5, 0])})
    assert [%{cone: %{armed: false, progress: 0.5}}] = Sim.view(begun, :a).own
    waiting = play(short, %{1 => way([[1, 0]], [5, 0])})
    assert [%{cone: %{armed: false, progress: +0.0}}] = Sim.view(waiting, :a).own
  end

  test "a death is told only to those who see it, and a body to those who find it" do
    people = %{1 => :a, 2 => :b, 3 => :sentry}
    state = start(["2.3", "##.", "1.."], people, constants: certain(health: 25))
    %{state: state, trace: trace} = Sim.resolve(state, %{2 => way([], [2, 0])})
    assert Enum.flat_map(Sim.trace_view(state, trace, :b), & &1.deaths) == [%{id: 3, side: :hostile, tile: [2, 0]}]
    assert Enum.flat_map(Sim.trace_view(state, trace, :a), & &1.deaths) == []
    assert Sim.view(state, :a).bodies == []

    state = play(state, %{1 => plan!(state, 1, [2, 2])})
    assert [%{id: 3, tile: [2, 0]}] = Sim.view(state, :a).bodies
    assert Sim.view(state, :a).ghosts == []
  end

  describe "a character behind another" do
    # 1 stands behind 2. They look the same way.
    setup do
      %{state: start(["1.2....."], %{1 => :a, 2 => :b}, constants: certain(health: 1000, sight_arc_deg: 180))}
    end

    test "sees it, and is not in what the other side is shown", %{state: state} do
      assert [%{id: 2, tile: [2, 0], facing: [1, 0]}] = Sim.view(state, :a).enemies
      assert %{enemies: [], ghosts: [], trails: []} = view = Sim.view(state, :b)
      refute [1, 0] in view.visible

      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => way([[1, 0]])})
      assert Enum.all?(Sim.trace_view(state, trace, :a), &match?(%{enemies: [%{id: 2, facing: [1, 0]}]}, &1))
      assert Enum.all?(Sim.trace_view(state, trace, :b), &match?(%{enemies: [], ghosts: [], shots: []}, &1))
      assert %{enemies: [], ghosts: [], trails: []} = Sim.view(after_turn, :b)
    end

    test "is not named by the shot that the other side sees land", %{state: state} do
      %{state: after_turn, trace: trace} = Sim.resolve(state, %{1 => way([], [2, 0])})
      shot = %{from: nil, shooter: nil, gun: nil, to: [2, 0], target: 2, hit: true, pct: nil, broke: nil}
      assert [%{shots: []}, %{shots: [^shot], enemies: []} | _] = Sim.trace_view(state, trace, :b)
      assert %{enemies: [], ghosts: [], own: [%{health: 825, facing: [1, 0]}]} = Sim.view(after_turn, :b)
    end

    test "is seen from the step in which the other turns round", %{state: state} do
      %{trace: trace} = Sim.resolve(state, %{2 => way([], [1, 0])})
      assert Sim.view(state, :b).enemies == []
      assert [%{enemies: [enemy]} | _] = Sim.trace_view(state, trace, :b)
      assert %{id: 1, kind: :player, side: :a, tile: [0, 0], facing: [1, 0], health: 1000, gun: "smg", from: nil} = enemy
    end

    test "changes no preview of the other, not even of a way through it", %{state: state} do
      elsewhere = put_in(state.characters[1].tile, {7, 0})

      for draft <- [draft([0, 0]), draft(nil, [0, 0]), draft([5, 0], [0, 0])] do
        assert Sim.plan(state, 2, draft) == Sim.plan(elsewhere, 2, draft)
      end
    end
  end

  # Whatever is hidden from a squad is replaced with something else, and nothing that the
  # squad gets may change. Besides that, who is shown is checked against who is in sight.
  test "nothing hidden gets through, over many random matches" do
    :rand.seed(:exsss, 42)

    nothing = %{enemies: 0, ghosts: 0, half_shots: 0, watchers: 0, heard: 0, broken: 0, unknown: 0, leaderless: 0}

    seen =
      for {map, seeds} <- [{yard01(), 1..25}, {office01(), 1..25}], seed <- seeds, reduce: nothing do
        seen ->
          {:ok, state} = Sim.new(constants(), map, seed, full_roster())

          {_, _, seen} =
            Enum.reduce(1..10, {state, %{}, seen}, fn _, {state, memories, seen} ->
              check_planning(state, memories)
              {plans, memories} = random_plans(state, memories)
              %{state: after_turn, trace: trace} = Sim.resolve(state, plans)
              for side <- [:a, :b], do: check_heard(state, trace, after_turn, side)
              seen = Enum.reduce([:a, :b], seen, &check_glass(state, trace, after_turn, &1, &2))
              seen = Enum.reduce([:a, :b], seen, &check_playback(state, trace, &1, &2))
              {after_turn, memories, seen}
            end)

          seen
      end

    # The matches were worth looking at.
    assert seen.enemies > 1000
    assert seen.ghosts > 1000
    assert seen.half_shots > 20
    assert seen.watchers > 200
    assert seen.heard > 200
    assert seen.broken > 50
    assert seen.unknown > 50
    assert seen.leaderless > 10
  end

  defp check_planning(state, memories) do
    for side <- [:a, :b] do
      view = Sim.view(state, side)
      scrambled = scramble(state, side)
      assert Jason.encode!(view)
      assert view == Sim.view(scrambled, side)

      assert Enum.map(view.enemies, &{&1.id, &1.tile, &1.facing}) ==
               in_sight(state.characters, state, state.open, side)

      for enemy <- view.enemies,
          do: assert(enemy |> Map.keys() |> Enum.sort() == [:facing, :gun, :health, :id, :kind, :side, :tile])

      for {id, %{side: ^side, health: health}} when health > 0 <- state.characters do
        draft = random_draft(state.board)
        assert Sim.plan(state, id, draft) == Sim.plan(scrambled, id, draft)
      end

      drafts =
        for {id, %{side: ^side, kind: :player, health: health}} when health > 0 <- state.characters,
            into: %{},
            do: {id, random_taken_draft(state, id)}

      # Bots that go with their players, and bots that go ahead.
      for drafts <- [drafts, %{}] do
        assert Sim.bot_plans(state, side, memories, drafts) == Sim.bot_plans(scrambled, side, memories, drafts)
      end
    end

    for {id, %{side: :hostile, health: health}} when health > 0 <- state.characters do
      assert Sim.hostile_plan(state, id, memories[id]) == Sim.hostile_plan(scramble(state, id), id, memories[id])
    end
  end

  # A squad knows a pane as it last saw it, also in the middle of a turn.
  defp check_glass(state, trace, after_turn, side, seen) do
    broken = fn view -> MapSet.new(for(%{tile: tile, broken: true} <- view.glass, do: List.to_tuple(tile))) end
    panes = MapSet.new(state.board.panes)

    known =
      for {view, step} <- Enum.zip(Sim.trace_view(state, trace, side), trace), reduce: broken.(Sim.view(state, side)) do
        known ->
          known = state |> panes_learned(step, own_eyes(step, side)) |> MapSet.intersection(panes) |> MapSet.union(known)
          assert broken.(view) == known
          known
      end

    view = Sim.view(after_turn, side)
    assert broken.(view) == known
    assert length(view.glass) == MapSet.size(panes)
    unknown = after_turn.open |> MapSet.intersection(panes) |> MapSet.difference(known) |> MapSet.size()
    leaderless = if Enum.any?(view.own, &(&1.alive and &1.kind == :player)), do: 0, else: Enum.count(view.own, & &1.alive)

    %{
      seen
      | broken: seen.broken + MapSet.size(known),
        unknown: seen.unknown + unknown,
        leaderless: seen.leaderless + leaderless
    }
  end

  defp check_heard(state, trace, after_turn, side) do
    heard =
      for step <- trace, tile <- unseen_shots(state, step, own_eyes(step, side)) do
        %{tile: Tuple.to_list(tile), turn: state.turn, step: step.step}
      end

    earlier = Enum.filter(Sim.view(state, side).heard, &(&1.turn == state.turn - 1))
    assert Sim.view(after_turn, side).heard == earlier ++ heard

    told =
      for view <- Sim.trace_view(state, trace, side),
          noise <- view.heard,
          do: Map.merge(noise, %{turn: state.turn, step: view.step})

    assert told == heard
  end

  defp check_playback(state, trace, side, seen) do
    views = Sim.trace_view(state, trace, side)
    assert Jason.encode!(views)
    scrambled = Sim.trace_view(scramble(state, side), Enum.map(trace, &scramble_step(&1, state, side)), side)

    # Field by field, so that a failure says which.
    for {view, other} <- Enum.zip(views, scrambled), {key, value} <- view do
      assert {view.step, key, other[key]} == {view.step, key, value}
    end

    for {view, step} <- Enum.zip(views, trace), reduce: seen do
      seen ->
        # Who died in the step was still there when it was looked at.
        characters =
          Map.new(step.characters, fn {id, character} ->
            {id, if(id in step.deaths, do: %{character | health: 1}, else: character)}
          end)

        in_sight = in_sight(characters, state, step.open, side)
        assert Enum.map(view.enemies, &{&1.id, &1.tile, &1.facing}) == in_sight
        keys = [:facing, :from, :gun, :health, :id, :kind, :side, :tile]
        for enemy <- view.enemies, do: assert(enemy |> Map.keys() |> Enum.sort() == keys)

        tiles = Enum.map(in_sight, &elem(&1, 1)) ++ view.visible ++ Enum.map(view.own, & &1.tile)
        Enum.each(view.shots, &check_shot(&1, tiles, Enum.map(view.own, fn character -> character.id end)))

        Map.merge(seen, %{
          enemies: seen.enemies + length(view.enemies),
          ghosts: seen.ghosts + length(view.ghosts),
          heard: seen.heard + length(view.heard),
          half_shots: seen.half_shots + Enum.count(view.shots, &(&1.from == nil or &1.to == nil)),
          watchers:
            seen.watchers + length(watchers(characters, state, step.open, side) -- Enum.map(in_sight, &elem(&1, 0)))
        })
    end
  end

  defp check_shot(shot, tiles, own) do
    assert shot.from in [nil | tiles]
    # Who breaks a pane knows, though it may not see the tile itself.
    assert shot.to in [nil | tiles] or (shot.broke == shot.to and shot.shooter in own)
    if shot.broke, do: assert({shot.to, shot.target, shot.hit} == {shot.broke, nil, false})
  end

  # Everybody who sees somebody of a squad, whether the squad sees them or not.
  defp watchers(characters, state, doors, side) do
    living = for {_, character} <- characters, character.health > 0, do: character
    {own, others} = Enum.split_with(living, &(&1.side == side))
    for other <- others, Enum.any?(own, &looks_at?(state, doors, other, &1.tile)), do: other.id
  end

  # The truth, worked out without what the match remembers.
  defp in_sight(characters, state, doors, side) do
    living = characters |> Map.values() |> Enum.filter(&(&1.health > 0)) |> Enum.sort_by(& &1.id)
    {own, others} = Enum.split_with(living, &(&1.side == side))

    for other <- others, Enum.any?(own, &looks_at?(state, doors, &1, other.tile)) do
      {other.id, Tuple.to_list(other.tile), Tuple.to_list(other.facing)}
    end
  end

  defp scramble(state, observer) do
    known = state.knowledge[observer]

    %{
      state
      | characters: scramble_characters(state, state.characters, state.open, observer),
        open: scramble_panes(state.board, state.open),
        random: nil,
        knowledge: %{observer => known}
    }
  end

  # Panes end no line of sight, so not even those in sight are needed besides what is known.
  defp scramble_panes(board, open) do
    Enum.into(
      Enum.filter(board.panes, fn _ -> Enum.random([true, false]) end),
      MapSet.difference(open, MapSet.new(board.panes))
    )
  end

  # A squad without a player knows whose post it has cleared, see `Knowledge.tour/2`.
  defp scramble_characters(state, characters, doors, observer) when observer in [:a, :b] do
    bodies = state.knowledge[observer].bodies

    Map.new(scrambled(state, characters, doors, observer), fn {id, character} ->
      {id, if(is_map_key(bodies, id), do: %{character | post: characters[id].post}, else: character)}
    end)
  end

  defp scramble_characters(state, characters, doors, observer), do: scrambled(state, characters, doors, observer)

  defp scrambled(state, characters, doors, observer) do
    known = state.knowledge[observer]

    Map.new(characters, fn {id, character} ->
      cond do
        character.side == observer or id == observer ->
          {id, character}

        # Hostiles are strangers to each other.
        character.side == :hostile and is_integer(observer) ->
          {id, scramble_mate(state, doors, characters[observer], character)}

        # Who died in this step too.
        id in known.seen ->
          {id, %{scramble_secrets(character) | kind: character.kind}}

        is_map_key(known.bodies, id) ->
          {id, %{scramble_secrets(character) | kind: character.kind, facing: random_facing(), gun: "scrambled"}}

        # What kind it is was seen.
        is_map_key(known.sightings, id) ->
          {id, %{scramble_hidden(character, random_tuple(state.board)) | kind: character.kind}}

        true ->
          {id, scramble_hidden(character, random_tuple(state.board))}
      end
    end)
  end

  defp scramble_mate(state, doors, eye, mate) do
    if mate.health > 0 and looks_at?(state, doors, eye, mate.tile),
      do: %{scramble_hidden(mate, mate.tile) | health: 1},
      else: scramble_hidden(mate, unseen_tuple(state, doors, [eye]))
  end

  defp scramble_hidden(character, tile) do
    hidden = %{health: :rand.uniform(100), tile: tile, facing: random_facing(), gun: "scrambled"}
    character |> scramble_secrets() |> Map.merge(hidden)
  end

  defp random_facing, do: Enum.random(Board.directions())

  defp scramble_secrets(character) do
    %{character | reload: 99, kind: :scrambled, cone: %{target: {0, 0}, arming: 99}, post: nil}
  end

  defp scramble_step(step, state, side) do
    known = step.knowledge[side]
    own? = &(step.characters[&1].side == side)
    hidden? = &(not own?.(&1) and &1 not in known.seen)
    eyes = own_eyes(step, side)

    shots =
      Enum.map(step.shots, fn shot ->
        shot =
          if hidden?.(shot.shooter), do: %{shot | from: random_tuple(state.board), gun: "scrambled", pct: 1}, else: shot

        to_seen? =
          (shot.broke != nil and own?.(shot.shooter)) or Enum.any?(eyes, &looks_at?(state, step.open, &1, shot.to))

        unseen = unseen_tuple(state, step.open, eyes)
        if to_seen?, do: shot, else: %{shot | to: unseen, hit: not shot.hit, pct: 1, target: 99, broke: unseen}
      end)

    keep = fn map -> Map.filter(map, fn {id, _} -> own?.(id) end) end

    %{
      step
      | characters: scramble_characters(%{state | knowledge: step.knowledge}, step.characters, step.open, side),
        actions: keep.(step.actions),
        moves: keep.(step.moves),
        open: scramble_panes(state.board, step.open),
        shots: shots,
        deaths: Enum.reject(step.deaths, hidden?),
        knowledge: %{side => known}
    }
  end

  defp own_eyes(step, side) do
    for {id, character} <- step.characters,
        character.side == side,
        character.health > 0 or id in step.deaths,
        do: character
  end

  defp random_tuple(board), do: board |> random_tile() |> List.to_tuple()

  defp unseen_tuple(state, doors, eyes) do
    tile = random_tuple(state.board)
    if Enum.any?(eyes, &looks_at?(state, doors, &1, tile)), do: unseen_tuple(state, doors, eyes), else: tile
  end
end
