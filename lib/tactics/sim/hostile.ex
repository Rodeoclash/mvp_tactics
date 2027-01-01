defmodule Tactics.Sim.Hostile do
  @moduledoc false
  # The three archetypes. They plan from a percept and their memory, with the same orders
  # that a player gives.
  #
  # Any of them turns on the spot when it is hurt by somebody it has not seen. Apart from
  # that, a patrol turns whose way led on after it saw somebody, and so do a sentry and a
  # hunter who no longer face as their post does.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Rules

  @patrol_tiles 5
  @hunter_tiles 6
  @hunter_stand_range 6

  # As the map is drawn, from the top.
  @clockwise [{0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}]

  @type memory :: %{
          # Its own health in the turn before
          health: pos_integer,
          # Whether it turned because it was hurt, and has neither seen anybody nor given up since
          turned: boolean,
          # Where it saw an enemy last, until it forgets
          target: Board.tile() | nil,
          # Turns since then, or since it was hurt last if it turned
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
    %{self: self} = percept
    memory = memory || first_memory(self)
    hurt? = self.health < memory.health
    memory = %{memory | health: self.health}

    if hurt? and not saw_anybody?(percept),
      do: turn(percept, memory),
      else: act(percept, recall(percept, memory))
  end

  defp first_memory(self) do
    %{health: self.health, turned: false, target: nil, quiet: 0, ran_from: nil, next: 0, expected: nil}
  end

  # Since the plan before. Whoever was in sight then, and left with the first step, does not
  # count: that sighting is of step 0.
  defp saw_anybody?(percept) do
    %{turn: turn, sightings: sightings} = percept
    Enum.any?(sightings, fn {_, sighting} -> sighting.turn == turn - 1 and sighting.step > 0 end)
  end

  # Right round at first, and then by quarters. Where it saw somebody before no longer
  # matters.
  defp turn(percept, memory) do
    eighths = if memory.turned, do: 2, else: 4
    {face(percept, beside(percept, eighths)), %{memory | turned: true, target: nil, quiet: 0, ran_from: nil}}
  end

  # The tile in front of it after a turn. At the edge of a map there may be none to turn to,
  # and then it is the one nearest to that.
  defp beside(percept, eighths) do
    %{self: self, board: board} = percept
    wanted = Enum.find_index(@clockwise, &(&1 == self.facing)) + eighths

    [0, 1, -1, 2, -2, 3, -3]
    |> Enum.map(&faced(%{self | facing: Enum.at(@clockwise, Integer.mod(wanted + &1, 8))}))
    |> Enum.find(&Board.inside?(board, &1))
  end

  defp act(percept, %{turned: true} = memory), do: {wait(percept), memory}

  defp act(percept, memory) do
    case percept.self.kind do
      :sentry -> {sentry(percept, memory), memory}
      :patrol -> patrol(percept, memory)
      :hunter -> hunter(percept, memory)
    end
  end

  defp recall(percept, memory) do
    case freshest(percept) do
      nil when memory.target == nil and not memory.turned ->
        memory

      nil ->
        memory = %{memory | quiet: memory.quiet + 1}
        if forgets?(percept, memory), do: %{memory | turned: false, target: nil, quiet: 0}, else: memory

      tile ->
        %{memory | turned: false, target: tile, quiet: 0}
    end
  end

  # A hunter who saw an enemy first has to get to where that was, or as near as it can.
  defp forgets?(percept, memory) do
    %{self: self, constants: constants} = percept

    memory.quiet >= constants.hostile_forget_turns and
      (self.kind != :hunter or memory.turned or self.tile in [memory.target, memory.ran_from])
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
    %{self: self} = percept

    cond do
      memory.target -> watch(percept, memory.target, "narrow")
      self.facing == self.post.facing -> watch(percept, faced(self.post), "medium")
      true -> turn_and_watch(percept, faced(self.post), "medium")
    end
  end

  # The tile in front of a post or a character.
  defp faced(eye) do
    %{tile: {x, y}, facing: {dx, dy}} = eye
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
      true -> {wait(percept), %{memory | ran_from: nil}}
    end
  end

  # Holds no cone.
  defp wait(percept), do: compile(percept, [], :infinity).plan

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
        wait(percept)

      Rules.faces?(constants, self, target) ->
        compile(percept, [["overwatch", [x, y], width]], :infinity).plan

      true ->
        turn_and_watch(percept, target, width)
    end
  end

  defp turn_and_watch(percept, {x, y}, width) do
    compile(percept, [["face", [x, y]], ["overwatch", [x, y], width]], :infinity).plan
  end

  defp compile(percept, orders, tile_limit) do
    {:ok, run} = Planner.compile(percept, %{"hold" => false, "orders" => orders}, tile_limit)
    run
  end
end
