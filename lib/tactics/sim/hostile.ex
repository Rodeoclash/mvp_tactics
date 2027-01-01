defmodule Tactics.Sim.Hostile do
  @moduledoc false
  # The three archetypes. They plan from a percept and their memory, with the same orders
  # that a player gives.
  #
  # Two of them turn on the spot: a patrol whose way led on after it saw somebody, and a
  # hunter who is back at its post. A sentry never has to, because it saw in its arc whatever
  # it aims at, and a hunter aims only at somebody in sight.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Rules

  @patrol_tiles 5
  @hunter_tiles 6
  @hunter_stand_range 6

  @type memory :: %{
          # Where it saw an enemy last, until it forgets
          target: Board.tile() | nil,
          # Turns since then
          quiet: non_neg_integer,
          # Hunters: where it set out for its target in the turn before, if it did
          ran_from: Board.tile() | nil,
          # Patrols: the waypoint to go to next
          next: non_neg_integer,
          # Patrols: where the turn before should have ended, and the waypoint after that
          expected: {Board.tile(), non_neg_integer} | nil
        }

  @spec plan(Percept.t(), memory | nil) :: {Plan.t(), memory}
  def plan(percept, memory) do
    memory = recall(percept, memory || %{target: nil, quiet: 0, ran_from: nil, next: 0, expected: nil})

    case percept.self.kind do
      :sentry -> sentry(percept, memory)
      :patrol -> patrol(percept, memory)
      :hunter -> hunter(percept, memory)
    end
  end

  defp recall(percept, memory) do
    case freshest(percept) do
      nil when memory.target == nil ->
        memory

      nil ->
        memory = %{memory | quiet: memory.quiet + 1}
        if forgets?(percept, memory), do: %{memory | target: nil, quiet: 0}, else: memory

      tile ->
        %{memory | target: tile, quiet: 0}
    end
  end

  # A hunter first has to get to where it saw the enemy, or as near as it can.
  defp forgets?(percept, memory) do
    %{self: self, constants: constants} = percept

    memory.quiet >= constants.hostile_forget_turns and
      (self.kind != :hunter or self.tile in [memory.target, memory.ran_from])
  end

  # Where an enemy was seen last in the turn just played. Among several, one in sight now,
  # then the latest, the nearest, and the lowest number.
  defp freshest(percept) do
    %{self: self, turn: turn, sightings: sightings, enemies: enemies} = percept
    in_sight = Enum.map(enemies, & &1.id)

    sightings
    |> Enum.filter(fn {_, sighting} -> sighting.turn == turn - 1 end)
    |> Enum.min_by(
      fn {id, sighting} ->
        {id not in in_sight, -sighting.step, Board.distance_squared(self.tile, sighting.tile), id}
      end,
      fn -> nil end
    )
    |> case do
      nil -> nil
      {_, sighting} -> sighting.tile
    end
  end

  defp sentry(percept, memory) do
    if memory.target,
      do: {watch(percept, memory.target, "narrow"), memory},
      else: {watch(percept, faced(percept.self.post), "medium"), memory}
  end

  defp faced(post) do
    %{tile: {x, y}, facing: {dx, dy}} = post
    {x + dx, y + dy}
  end

  defp patrol(percept, %{target: nil} = memory) do
    %{self: self} = percept
    route = self.post.route

    next =
      case memory.expected do
        {tile, next} when tile == self.tile -> next
        _ -> memory.next
      end

    {passed, ahead} = Enum.split(route, next)
    orders = Enum.map(ahead ++ passed, fn {x, y} -> ["go", [x, y]] end)
    run = compile(percept, orders, @patrol_tiles)
    reached = Enum.count(Enum.take_while(run.orders, & &1.complete))

    {run.plan, %{memory | next: next, expected: {run.tile, rem(next + reached, length(route))}}}
  end

  defp patrol(percept, memory), do: {watch(percept, memory.target, "medium"), memory}

  defp hunter(percept, memory) do
    %{self: self} = percept

    near =
      percept.enemies
      |> Enum.filter(&Board.within?(self.tile, &1.tile, @hunter_stand_range))
      |> Enum.min_by(&{Board.distance_squared(self.tile, &1.tile), &1.id}, fn -> nil end)

    cond do
      near -> {watch(percept, near.tile, "narrow"), %{memory | target: near.tile, ran_from: nil}}
      memory.target -> {run(percept, "sprint", memory.target), %{memory | ran_from: self.tile}}
      self.tile != self.post.tile -> {run(percept, "go", self.post.tile), %{memory | ran_from: nil}}
      self.facing != self.post.facing -> {face(percept, faced(self.post)), %{memory | ran_from: nil}}
      true -> {compile(percept, [], :infinity).plan, %{memory | ran_from: nil}}
    end
  end

  defp face(percept, {x, y}), do: compile(percept, [["face", [x, y]]], :infinity).plan

  defp run(percept, how, {x, y}), do: compile(percept, [[how, [x, y]]], @hunter_tiles).plan

  # Holds the cone that is up if it is the right one, or else sets it up, after turning to it
  # if it has to.
  defp watch(percept, target, width) do
    %{self: self, constants: constants} = percept
    {x, y} = target

    cond do
      self.cone == %{target: target, width: width} and Plan.empty(constants, self)["hold"] ->
        Plan.empty(constants, self)

      # It walked onto the tile since. There is no way to point a cone at it.
      target == self.tile ->
        compile(percept, [], :infinity).plan

      true ->
        turn = if Rules.faces?(constants, self, target), do: [], else: [["face", [x, y]]]
        compile(percept, turn ++ [["overwatch", [x, y], width]], :infinity).plan
    end
  end

  defp compile(percept, orders, tile_limit) do
    {:ok, run} = Planner.compile(percept, %{"hold" => false, "orders" => orders}, tile_limit)
    run
  end
end
