defmodule Tactics.Sim.View do
  # What a squad is shown. Nothing else of this context may reach a client but plans and
  # previews of the squad's own characters, so every field here is a decision: anything
  # about an enemy comes from the squad's knowledge, or from an enemy it has in sight.
  @moduledoc false

  alias Tactics.Sim.Board
  alias Tactics.Sim.Rules
  alias Tactics.Sim.State

  @spec view(State.t(), :a | :b) :: map
  def view(state, side) do
    %{board: board, characters: characters} = state
    known = known(state.knowledge, side)
    own = own(characters, side)
    {[visible], _} = visible(state, [{eyes(own, []), state.doors}])

    Map.merge(
      %{
        turn: state.turn,
        side: side,
        map: board.layout,
        own: for(character <- own, do: own_character(character, cone_tiles(state, state.doors, character))),
        enemies: for(id <- known.seen, do: enemy(characters[id])),
        trails:
          for {id, pieces} <- Enum.sort(known.trails), not is_map_key(known.bodies, id) do
            %{id: id, side: characters[id].side, pieces: pieces |> Enum.reverse() |> Enum.map(&trail_piece/1)}
          end,
        visible: visible
      },
      remembered(board, characters, known)
    )
  end

  @spec trace_view(State.t(), [map], :a | :b) :: [map]
  def trace_view(state, trace, side) do
    {visible, _} = visible(state, Enum.map(trace, &{&1.characters |> own(side) |> eyes(&1.deaths), &1.doors}))
    start = %{characters: state.characters, seen: known(state.knowledge, side).seen}

    {views, _} =
      Enum.map_reduce(Enum.zip(trace, visible), {start, %{}}, fn {step, visible}, {before, cones} ->
        {view, cones} = step_view(state, step, side, visible, before, cones)
        {view, {%{characters: step.characters, seen: known(step.knowledge, side).seen}, cones}}
      end)

    views
  end

  defp step_view(state, step, side, visible, before, cones) do
    %{characters: characters} = step
    known = known(step.knowledge, side)
    own = own(characters, side)

    # Most cones stay as they are for several steps, and working one out is not free.
    cones = Map.new(own, &cone_entry(state, step.doors, &1, cones))

    view =
      Map.merge(
        %{
          step: step.step,
          own:
            Enum.map(own, fn character ->
              %{id: id} = character
              move = Map.get(step.moves, id, %{path: [], stopped: false})

              character
              |> own_character(cones[cone_key(character, step.doors)])
              |> Map.merge(%{
                did: Map.get(step.actions, id, "idle"),
                path: Enum.map(move.path, &to_list/1),
                stopped: move.stopped
              })
            end),
          enemies:
            for id <- known.seen do
              from = if id in before.seen, do: to_list(before.characters[id].tile)
              characters[id] |> enemy() |> Map.put(:from, from)
            end,
          shots: Enum.flat_map(step.shots, &shot(&1, characters, side, known, visible)),
          deaths:
            for id <- step.deaths, characters[id].side == side or id in known.seen do
              body(characters[id])
            end,
          visible: visible
        },
        remembered(state.board, characters, known)
      )

    {view, cones}
  end

  # Of a shot, each end is told only if the squad sees it.
  defp shot(shot, characters, side, known, visible) do
    own? = characters[shot.shooter].side == side
    from? = own? or shot.shooter in known.seen
    # A squad sees the tile of each of its own, so this covers shots at them too.
    to? = to_list(shot.to) in visible

    from =
      if from?,
        do: %{from: to_list(shot.from), shooter: shot.shooter, gun: shot.gun},
        else: %{from: nil, shooter: nil, gun: nil}

    to = if to?, do: %{to: to_list(shot.to), target: shot.target, hit: shot.hit}, else: %{to: nil, target: nil, hit: nil}
    # The chance gives away the distance, so it is only told of the squad's own shots.
    pct = if own? and to?, do: shot.pct

    if from? or to?, do: [from |> Map.merge(to) |> Map.put(:pct, pct)], else: []
  end

  defp remembered(board, characters, known) do
    %{
      ghosts:
        for {id, sighting} <- Enum.sort(known.sightings),
            id not in known.seen,
            not is_map_key(known.bodies, id) do
          %{
            id: id,
            side: characters[id].side,
            tile: to_list(sighting.tile),
            facing: to_list(sighting.facing),
            gun: sighting.gun,
            turn: sighting.turn
          }
        end,
      bodies: for({id, _} <- Enum.sort(known.bodies), do: body(characters[id])),
      doors: doors(board, known.doors)
    }
  end

  defp doors(board, open) do
    for y <- 0..(board.height - 1), x <- 0..(board.width - 1), Board.door?(board, {x, y}) do
      %{tile: [x, y], open: MapSet.member?(open, {x, y})}
    end
  end

  # A squad of which nobody is in the match knows nothing.
  defp known(knowledge, side) do
    Map.get(knowledge, side, %{seen: [], sightings: %{}, trails: %{}, doors: MapSet.new(), bodies: %{}})
  end

  defp own(characters, side) do
    characters |> Map.values() |> Enum.filter(&(&1.side == side)) |> Enum.sort_by(& &1.id)
  end

  defp own_character(character, cone_tiles) do
    character |> described() |> Map.merge(%{alive: character.health > 0, cone: cone(character.cone, cone_tiles)})
  end

  defp enemy(character), do: character |> described() |> Map.put(:side, character.side)

  defp described(character) do
    %{id: id, tile: tile, facing: facing, health: health, gun: gun} = character
    %{id: id, tile: to_list(tile), facing: to_list(facing), health: health, gun: gun}
  end

  defp cone(nil, _tiles), do: nil
  defp cone(cone, tiles), do: %{target: to_list(cone.target), tiles: tiles, armed: cone.arming == 0}

  defp body(character), do: %{id: character.id, side: character.side, tile: to_list(character.tile)}

  defp cone_key(character, doors), do: {character.tile, character.gun, character.cone && character.cone.target, doors}

  defp cone_entry(state, doors, character, cones) do
    key = cone_key(character, doors)
    {key, Map.get_lazy(cones, key, fn -> cone_tiles(state, doors, character) end)}
  end

  defp cone_tiles(_state, _doors, %{cone: nil}), do: nil

  defp cone_tiles(state, doors, character) do
    %{constants: constants, board: board} = state

    tiles =
      Rules.cone_tiles(constants, board, doors, constants.guns[character.gun], character.tile, character.cone.target)

    Enum.map(tiles, &to_list/1)
  end

  # From where and which way a squad looks. Who dies in a step still saw in it.
  defp eyes(own, deaths) do
    for character <- own, character.health > 0 or character.id in deaths, do: Map.take(character, [:tile, :facing])
  end

  # The tiles in sight for each of several moments. Most characters stand still for most of
  # a turn, so what one sees from a tile is worked out once.
  defp visible(state, moments) do
    Enum.map_reduce(moments, %{}, fn {eyes, doors}, cache ->
      keys = Enum.map(eyes, &{&1, doors})
      cache = Enum.reduce(keys, cache, &Map.put_new_lazy(&2, &1, fn -> visible_from(state, &1) end))
      {keys |> Enum.map(&cache[&1]) |> :ordsets.union() |> Enum.map(fn {y, x} -> [x, y] end), cache}
    end)
  end

  # By row and then by column, which is the order of an ordset and that of a board.
  defp visible_from(state, {eye, doors}) do
    for {x, y} <- Rules.tiles_in_sight(state.constants, state.board, doors, eye), do: {y, x}
  end

  defp trail_piece(piece), do: piece |> Enum.reverse() |> Enum.map(&to_list/1)

  defp to_list({x, y}), do: [x, y]
end
