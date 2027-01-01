defmodule Tactics.Sim.Hostile do
  @moduledoc false
  # The three archetypes. They plan from a percept and their memory, with the same drafts that
  # a player sends: one move, then one aim.
  #
  # What they do with nobody on their mind:
  #
  # - a sentry and a hunter stand at their post and aim the way it faces;
  # - a patrol walks to the next waypoint of its route and aims the way it goes on from there.
  #
  # Somebody is on their mind from when they see an enemy until they have seen nobody for
  # `hostile_forget_turns`. Then a sentry and a patrol stand and aim at where that was, and a
  # hunter runs up to there first. Any of them turns round when it is hurt by somebody it has
  # not seen.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Rules

  @patrol_tiles 5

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
          # Hunters: where it stood in the turn before, if it was after somebody
          chased_from: Board.tile() | nil,
          # Patrols: the waypoint that it goes to
          waypoint: non_neg_integer
        }

  @spec plan(Percept.t(), memory | nil) :: {Plan.t(), memory}
  def plan(percept, memory) do
    %{self: self} = percept
    memory = memory || %{health: self.health, turned: false, target: nil, quiet: 0, chased_from: nil, waypoint: 0}
    hurt? = self.health < memory.health
    memory = %{memory | health: self.health}

    if hurt? and not saw_anybody?(percept),
      do: turn(percept, memory),
      else: act(percept, recall(percept, memory))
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

    {aim(percept, beside(percept, percept.self.facing, eighths)),
     %{memory | turned: true, target: nil, quiet: 0, chased_from: nil}}
  end

  # The tile next to it that is so many eighths of a turn on from a direction. At the edge of a
  # map there may be none, and then it is the one nearest to that.
  defp beside(percept, direction, eighths) do
    %{self: self, board: board} = percept
    ahead = Enum.find_index(@clockwise, &(&1 == direction)) + eighths

    [0, 1, -1, 2, -2, 3, -3]
    |> Enum.map(&in_front(%{self | facing: Enum.at(@clockwise, Integer.mod(ahead + &1, 8))}))
    |> Enum.find(&Board.inside?(board, &1))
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
      (self.kind != :hunter or memory.turned or self.tile == memory.chased_from)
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

  defp act(_percept, %{turned: true} = memory), do: {Plan.empty(), memory}

  defp act(percept, memory) do
    case {percept.self.kind, memory.target} do
      {:sentry, nil} -> {guard(percept), memory}
      {:patrol, nil} -> patrol(percept, memory)
      {:hunter, nil} -> {go_home(percept), %{memory | chased_from: nil}}
      {:hunter, target} -> {hunt(percept, target), %{memory | chased_from: percept.self.tile}}
      {_, target} -> {watch(percept, target), memory}
    end
  end

  # Aims the way the post faces.
  defp guard(percept), do: aim(percept, beside(percept, percept.self.post.facing, 0))

  # Goes for one waypoint a turn, and passes over those on which it sees somebody stand.
  defp patrol(percept, memory) do
    %{self: self, occupied: occupied} = percept
    route = Enum.with_index(self.post.route)

    case next_waypoint(route, memory.waypoint, [self.tile | MapSet.to_list(occupied)]) do
      nil ->
        {guard(percept), memory}

      {tile, index} ->
        {after_it, _} = next_waypoint(route, index, [tile]) || {nil, index}
        {walk(percept, tile, @patrol_tiles, &way_on(percept, &1, after_it)), %{memory | waypoint: index}}
    end
  end

  # The first one from `index` on, round the route, that is not on one of the tiles.
  defp next_waypoint(route, index, tiles) do
    {passed, ahead} = Enum.split(route, index)
    Enum.find(ahead ++ passed, fn {tile, _} -> tile not in tiles end)
  end

  defp go_home(percept) do
    %{self: self} = percept
    %{tile: home} = self.post
    if self.tile == home, do: guard(percept), else: walk(percept, home, :infinity, fn _ -> in_front(self.post) end)
  end

  # Aims along the way that is left, or if there is none at the tile that `arrived` gives.
  defp walk(percept, tile, tile_limit, arrived) do
    run = compile(percept, tile, nil, tile_limit)
    target = if run.tile == tile, do: arrived.(run), else: way_on(percept, run, tile)
    compile(percept, tile, target, tile_limit).plan
  end

  # The next tile of the way to a tile, from where a run ends.
  defp way_on(_percept, _run, nil), do: nil

  defp way_on(percept, run, tile) do
    {:ok, [next | _]} = Planner.path(percept, run.doors, run.tile, tile)
    next
  end

  # Stands if the enemy is in sight and in range of its gun. Otherwise it runs, but not onto the
  # tile itself, so that it has something to aim at.
  defp hunt(percept, target) do
    %{self: self, gun: gun, enemies: enemies} = percept
    in_range? = Enum.any?(enemies, &(&1.tile == target)) and Board.within?(self.tile, target, gun.range)

    case Planner.path(percept, percept.doors, self.tile, target) do
      {:ok, [_, _ | _] = path} when not in_range? ->
        short = length(path) - 1
        run = compile(percept, target, nil, short)
        compile(percept, target, towards(run.tile, target, gun.range), short).plan

      # It is there, or sees somebody whom it cannot get to.
      {:ok, _} ->
        watch(percept, target)

      {:error, :no_path} ->
        watch(percept, target)
    end
  end

  # A cone that already covers the target stays as it is, because another would have to arm.
  defp watch(percept, target) do
    %{self: self, constants: constants, board: board, doors: doors, gun: gun} = percept

    cond do
      # It walked onto the tile since. There is no way to point at it.
      target == self.tile -> aim(percept, beside(percept, self.facing, 0))
      self.cone && Rules.in_cone?(constants, board, doors, gun, self.tile, self.cone.target, target) -> Plan.empty()
      true -> aim(percept, towards(self.tile, target, gun.range))
    end
  end

  # A cone that is up with the same target stays as it is.
  defp aim(%{self: %{cone: %{target: target}}}, target), do: Plan.empty()
  defp aim(percept, target), do: compile(percept, nil, target, :infinity).plan

  # The tile in front of a post or a character.
  defp in_front(eye) do
    %{tile: {x, y}, facing: {dx, dy}} = eye
    {x + dx, y + dy}
  end

  # The target if it is in range, or the last tile on the line to it that is.
  defp towards({x, y} = from, {tx, ty}, range) do
    {dx, dy} = {tx - x, ty - y}
    long = max(abs(dx), abs(dy))
    on_line = fn distance, i -> Integer.floor_div(2 * distance * i + long, 2 * long) end

    long..1//-1
    |> Enum.map(&{x + on_line.(dx, &1), y + on_line.(dy, &1)})
    |> Enum.find(&Board.within?(from, &1, range))
  end

  defp compile(percept, move, aim, tile_limit) do
    draft = %{"move" => to_list(move), "aim" => to_list(aim)}
    {:ok, run} = Planner.compile(percept, draft, tile_limit)
    run
  end

  defp to_list(nil), do: nil
  defp to_list({x, y}), do: [x, y]
end
