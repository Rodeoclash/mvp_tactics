defmodule Tactics.Sim.Bot do
  @moduledoc false
  # A bot on a squad. It plans from the percept of its squad, which is what a player in its
  # place would plan from, and from its memory of a shot that the squad heard.
  #
  # - With an enemy in sight that it could shoot at from where it stands, it stands and aims.
  # - With one that the squad knows of, or a shot that it heard, it goes towards that place until
  #   it could shoot there, and aims.
  # - Otherwise it keeps near the nearest player of the squad and aims the way that one faces.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Conduct
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Planner

  # How far away from its player it stays.
  @near 2

  @type memory :: %{
          # Where the last shot came from that the squad heard, until the bot forgets
          heard: Board.tile() | nil,
          # Turns since then
          quiet: non_neg_integer
        }

  @spec plan(Percept.t(), memory | nil) :: {Planner.run(), memory}
  def plan(percept, memory) do
    memory = recall(percept, memory || %{heard: nil, quiet: 0})

    run =
      case {in_reach(percept), last_known(percept, memory)} do
        {nil, nil} -> follow(percept)
        {nil, tile} -> approach(percept, tile)
        {tile, _} -> Conduct.watch(percept, tile)
      end

    {run, memory}
  end

  # A shot counts only if the squad sees nobody.
  defp recall(percept, memory) do
    %{self: self, constants: constants, heard: heard} = percept

    cond do
      saw_anybody?(percept) ->
        %{memory | heard: nil}

      heard != [] ->
        %{tile: tile} = Enum.min_by(heard, &{-&1.step, Board.distance_squared(self.tile, &1.tile), &1.tile})
        %{heard: tile, quiet: 0}

      memory.heard != nil and memory.quiet + 1 < constants.hostile_forget_turns ->
        %{memory | quiet: memory.quiet + 1}

      true ->
        %{memory | heard: nil}
    end
  end

  # In the turn just played.
  defp saw_anybody?(percept) do
    Enum.any?(percept.sightings, fn {_, sighting} -> sighting.turn == percept.turn - 1 end)
  end

  # The nearest enemy whom it could shoot at if it turned. That the squad sees somebody is not
  # enough: there may be a wall between that one and the bot.
  defp in_reach(percept) do
    %{self: self, board: board, doors: doors, gun: gun, enemies: enemies} = percept

    enemies
    |> Enum.filter(&Board.sees?(board, doors, self.tile, &1.tile, gun.range))
    |> nearest(self)
  end

  # An enemy in sight, then a shot that was heard, and then the latest place where one was seen.
  defp last_known(percept, memory) do
    %{self: self, enemies: enemies, sightings: sightings} = percept

    nearest(enemies, self) || seen_last(self, sightings, percept.turn - 1) || memory.heard ||
      seen_last(self, sightings, 0)
  end

  defp seen_last(self, sightings, since) do
    sightings
    |> Enum.filter(fn {_, sighting} -> sighting.turn >= since end)
    |> Enum.min_by(
      fn {id, sighting} ->
        {-sighting.turn, -sighting.step, Board.distance_squared(self.tile, sighting.tile), id}
      end,
      fn -> nil end
    )
    |> case do
      nil -> nil
      {_, sighting} -> sighting.tile
    end
  end

  defp nearest(people, self) do
    case nearest_one(people, self) do
      nil -> nil
      %{tile: tile} -> tile
    end
  end

  defp nearest_one(people, self) do
    Enum.min_by(people, &{Board.distance_squared(self.tile, &1.tile), &1.id}, fn -> nil end)
  end

  # To the first tile of the way from which it could shoot at the place. The last tile before it
  # is always one.
  defp approach(percept, target) do
    %{self: self, board: board, doors: doors, gun: gun} = percept

    if Board.sees?(board, doors, self.tile, target, gun.range) do
      Conduct.watch(percept, target)
    else
      case Planner.path(percept, doors, self.tile, target) do
        {:ok, path} ->
          way = until_clear(path, percept, target, doors)
          Conduct.go(percept, way, &Conduct.towards(&1.tile, target, gun.range))

        {:error, :no_path} ->
          Conduct.watch(percept, target)
      end
    end
  end

  # A door on the way is open once the bot has come to it.
  defp until_clear([tile | rest], percept, target, doors) do
    doors = MapSet.put(doors, tile)

    if Board.sees?(percept.board, doors, tile, target, percept.gun.range),
      do: [tile],
      else: [tile | until_clear(rest, percept, target, doors)]
  end

  # Without a player left it stays where it is.
  defp follow(percept) do
    %{self: self, mates: mates} = percept

    case mates |> Enum.filter(&(&1.kind == :player)) |> nearest_one(self) do
      nil -> look(percept, [], self.facing)
      %{tile: tile, facing: facing} -> look(percept, way_to(percept, tile), facing)
    end
  end

  # As far as it takes to be near. Empty if it is, or if there is no way.
  defp way_to(percept, tile) do
    near? = &Board.within?(&1, tile, @near)

    if near?.(percept.self.tile) do
      []
    else
      case Planner.path(percept, percept.doors, percept.self.tile, tile) do
        {:ok, path} -> Enum.take(path, Enum.find_index(path, near?) + 1)
        {:error, :no_path} -> []
      end
    end
  end

  # Goes along a path and aims in a direction, or keeps the cone if it stays and has that one.
  defp look(percept, path, direction) do
    %{self: %{cone: cone}, board: board, gun: gun} = percept
    ahead = &Board.ahead(board, &1.tile, direction, gun.range)

    if path == [] and cone != nil and cone.target == ahead.(percept.self),
      do: Conduct.keep(percept),
      else: Conduct.go(percept, path, ahead)
  end
end
