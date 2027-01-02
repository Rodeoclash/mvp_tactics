defmodule Tactics.Sim.Knowledge do
  @moduledoc false
  # What each observer knows. A squad is one observer, and every hostile is one of its own.
  # It is kept in the match state, and brought up to date after the moves of every step.
  #
  # That somebody sees an enemy says nothing about whether the enemy sees them.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Rules

  @type id :: pos_integer
  # A squad by its name, or a hostile by its number
  @type observer :: atom | id
  @type moment :: {turn :: non_neg_integer, step :: non_neg_integer}
  @type sighting :: %{
          tile: Board.tile(),
          facing: Board.direction(),
          gun: Rules.gun_id(),
          turn: non_neg_integer,
          step: non_neg_integer
        }
  # A shot that was heard. Nothing else is learned of it.
  @type noise :: %{tile: Board.tile(), turn: pos_integer, step: pos_integer}
  @type known :: %{
          # Living enemies in sight, by id
          seen: [id],
          # Where every enemy was seen last, those in sight included
          sightings: %{id => sighting},
          # The way of each enemy in the turn just played, in pieces, latest first
          trails: %{id => [[Board.tile()]]},
          # Shots of the last two turns whose shooter was not in sight in that step, the earliest
          # first
          heard: [noise],
          # Doors known to be open, and panes known to be broken
          open: Board.open(),
          # Enemies known to be dead, and where they lie
          bodies: %{id => Board.tile()}
        }
  @type t :: %{observer => known}
  @type tour :: %{others: [Board.tile()], posts: [Board.tile()], own: Board.tile()}

  def observer(%{side: :hostile, id: id}), do: id
  def observer(%{side: side}), do: side

  @spec new(Rules.constants(), Board.t(), Board.open(), map) :: t
  def new(constants, board, open, characters) do
    characters
    |> Map.new(fn {_, character} -> {observer(character), nothing()} end)
    |> observe(constants, board, open, characters, {0, constants.steps_per_turn})
  end

  @doc "What an observer knows who has never seen or heard anything."
  @spec nothing() :: known
  def nothing, do: %{seen: [], sightings: %{}, trails: %{}, heard: [], open: MapSet.new(), bodies: %{}}

  @doc "A turn begins with the enemies that are in sight now. Trails start anew from them."
  @spec begin_turn(t, map, turn :: pos_integer) :: t
  def begin_turn(knowledge, characters, turn) do
    Map.new(knowledge, fn {observer, known} ->
      seen = Enum.map(known.seen, &characters[&1])

      {observer,
       %{
         known
         | sightings: put_sightings(known.sightings, seen, {turn, 0}),
           trails: Map.new(seen, &{&1.id, [[&1.tile]]}),
           heard: Enum.filter(known.heard, &(&1.turn == turn - 1))
       }}
    end)
  end

  @doc "Takes in what everyone sees, after the moves of a step."
  @spec observe(t, Rules.constants(), Board.t(), Board.open(), map, moment) :: t
  def observe(knowledge, constants, board, open, characters, moment) do
    groups = groups(characters)
    dead = for {_, character} <- characters, character.health == 0, do: character

    Map.new(knowledge, fn {observer, known} ->
      members = Map.get(groups, observer, [])
      sees? = fn tile -> Enum.any?(members, &Rules.sees?(constants, board, open, &1, tile)) end
      seen = seen(members, groups, sees?)

      {observer,
       %{
         known
         | seen: Enum.map(seen, & &1.id),
           sightings: known.sightings |> put_sightings(seen, moment) |> drop_disproved(seen, sees?, moment),
           trails: put_trails(known, seen),
           open: for(tile <- open, not MapSet.member?(known.open, tile), sees?.(tile), into: known.open, do: tile),
           bodies:
             for(
               body <- dead,
               side(observer) != body.side,
               not is_map_key(known.bodies, body.id),
               sees?.(body.tile),
               into: known.bodies,
               do: {body.id, body.tile}
             )
       }}
    end)
  end

  @doc """
  Takes in the shots of a step, after `observe/6`. `characters` are as they were when the shots
  were fired, so who dies of one still hears them.
  """
  @spec hear(t, Rules.constants(), Board.t(), Board.open(), map, shots :: [map], moment) :: t
  def hear(knowledge, _constants, _board, _open, _characters, [], _moment), do: knowledge

  def hear(knowledge, constants, board, open, characters, shots, {turn, step}) do
    groups = groups(characters)

    Map.new(knowledge, fn {observer, known} ->
      members = Map.get(groups, observer, [])

      heard =
        for shot <- shots,
            loud = constants.guns[shot.gun].loud,
            Enum.any?(members, &Board.within?(&1.tile, shot.from, loud)),
            shooter = characters[shot.shooter],
            observer(shooter) != observer,
            not Enum.any?(members, &Rules.sees?(constants, board, open, &1, shot.from)),
            do: %{tile: shot.from, turn: turn, step: step}

      # The order of the shots is that of the shooters' numbers, which nobody is told.
      {observer, %{known | heard: known.heard ++ Enum.sort_by(heard, & &1.tile)}}
    end)
  end

  @doc "Enemies who died in a step in sight of an observer are known to be dead."
  @spec witness(t, map, died :: [id]) :: t
  def witness(knowledge, _characters, []), do: knowledge

  def witness(knowledge, characters, died) do
    Map.new(knowledge, fn {observer, known} ->
      bodies = for id <- died, id in known.seen, into: known.bodies, do: {id, characters[id].tile}
      {observer, %{known | bodies: bodies}}
    end)
  end

  @doc """
  Takes in the shots of a step that broke a pane. Whoever had the pane in sight knows, and so does
  who fired: the line to the target crosses the pane, though one to the pane itself may not be
  clear. `characters` are as they were when the shots were fired.
  """
  @spec see_breaks(t, Rules.constants(), Board.t(), Board.open(), map, shots :: [map]) :: t
  def see_breaks(knowledge, _constants, _board, _open, _characters, []), do: knowledge

  def see_breaks(knowledge, constants, board, open, characters, shots) do
    groups = groups(characters)

    Map.new(knowledge, fn {observer, known} ->
      members = Map.get(groups, observer, [])

      seen =
        for %{broke: pane, shooter: shooter} <- shots,
            observer(characters[shooter]) == observer or
              Enum.any?(members, &Rules.sees?(constants, board, open, &1, pane)),
            into: known.open,
            do: pane

      {observer, %{known | open: seen}}
    end)
  end

  @doc "A turn is over: who is in sight now, with the eyes of those still alive."
  @spec settle(t, Rules.constants(), Board.t(), Board.open(), map) :: t
  def settle(knowledge, constants, board, open, characters) do
    groups = groups(characters)

    Map.new(knowledge, fn {observer, known} ->
      members = Map.get(groups, observer, [])

      seen =
        Enum.filter(known.seen, fn id ->
          enemy = characters[id]

          enemy.health > 0 and Enum.any?(members, &Rules.sees?(constants, board, open, &1, enemy.tile))
        end)

      {observer, %{known | seen: seen}}
    end)
  end

  @doc """
  The places that a squad without a player goes round: the starts of the other squads in the match but
  for those that it knows to be dead to the last, the posts of the map but for those whose hostile it
  knows to be dead, and its own start.

  All of it follows from the map and the lobby, which everybody has seen, and from what the squad has
  seen. Which posts were taken at all it is not told.
  """
  @spec tour(state :: map, side :: atom) :: tour
  def tour(state, side) do
    %{board: board, characters: characters, knowledge: knowledge} = state
    bodies = Map.fetch!(knowledge, side).bodies
    left = for {id, character} <- characters, not is_map_key(bodies, id), into: MapSet.new(), do: character.side
    cleared = for {id, _} <- bodies, %{post: %{tile: tile}} <- [characters[id]], do: tile

    %{
      others: for({other, [start | _]} <- board.starts, other != side and other in left, do: start.tile),
      posts: Enum.map(board.posts, & &1.tile) -- cleared,
      own: hd(board.starts[side]).tile
    }
  end

  @doc "All that a character may plan from: what its observer knows, and nothing else."
  @spec percept(state :: map, id) :: Percept.t()
  def percept(state, id) do
    character = Map.fetch!(state.characters, id)
    observer = observer(character)
    known = Map.fetch!(state.knowledge, observer)

    hostile? = character.side == :hostile

    friends =
      for {_, friend} <- state.characters,
          friend.health > 0 and friend.side == character.side and friend.id != id,
          # A hostile is not told where the others are. It has to see them.
          not hostile? or Rules.sees?(state.constants, state.board, state.open, character, friend.tile),
          do: Map.take(friend, [:id, :kind, :tile, :facing])

    enemies = for enemy <- known.seen, do: %{id: enemy, tile: state.characters[enemy].tile}

    %Percept{
      constants: state.constants,
      board: Board.without_places(state.board),
      turn: state.turn,
      self: character,
      gun: state.constants.guns[character.gun],
      open: known.open,
      enemies: enemies,
      # A hostile never learns that an enemy is dead. A squad is shown the body.
      sightings: if(hostile?, do: known.sightings, else: Map.drop(known.sightings, Map.keys(known.bodies))),
      heard: Enum.filter(known.heard, &(&1.turn == state.turn - 1)),
      mates: if(hostile?, do: [], else: friends),
      occupied: MapSet.new(friends ++ enemies, & &1.tile)
    }
  end

  defp groups(characters) do
    characters |> Map.values() |> Enum.filter(&(&1.health > 0)) |> Enum.group_by(&observer/1)
  end

  defp seen([], _groups, _sees?), do: []

  defp seen([%{side: side} | _], groups, sees?) do
    enemies = for {_, group} <- groups, enemy <- group, enemy.side != side, sees?.(enemy.tile), do: enemy
    Enum.sort_by(enemies, & &1.id)
  end

  defp side(observer) when is_integer(observer), do: :hostile
  defp side(observer), do: observer

  defp put_sightings(sightings, seen, {turn, step}) do
    Enum.reduce(seen, sightings, fn character, sightings ->
      sighting = character |> Map.take([:tile, :facing, :gun]) |> Map.merge(%{turn: turn, step: step})
      Map.put(sightings, character.id, sighting)
    end)
  end

  # A sighting of this turn stays even if its tile is in view and empty: an enemy who steps
  # out of sight nearly always leaves a tile that is still in sight.
  defp drop_disproved(sightings, seen, sees?, {turn, _}) do
    in_sight = Enum.map(seen, & &1.id)

    Map.reject(sightings, fn {id, sighting} ->
      sighting.turn < turn and id not in in_sight and sees?.(sighting.tile)
    end)
  end

  defp put_trails(known, seen) do
    Enum.reduce(seen, known.trails, fn %{id: id, tile: tile}, trails ->
      case {id in known.seen, trails[id]} do
        {true, [[^tile | _] | _]} -> trails
        {true, [piece | pieces]} -> Map.put(trails, id, [[tile | piece] | pieces])
        {_, pieces} -> Map.put(trails, id, [[tile] | pieces || []])
      end
    end)
  end
end
