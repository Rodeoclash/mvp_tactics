defmodule Tactics.Sim.Hostile do
  @moduledoc false
  # The three archetypes. They plan from a percept and their memory.
  #
  # What they do with nobody on their mind:
  #
  # - a sentry and a hunter stand at their post and aim the way it faces;
  # - a patrol walks to the next waypoint of its route and aims the way it goes on from there.
  #
  # Somebody is on their mind from when they see an enemy, or hear a shot from somewhere, until
  # they have seen and heard nobody for `hostile_forget_turns`. Then:
  #
  # - a sentry stands and aims at where that was;
  # - a patrol gets out of sight of where it saw the enemy, and aims at the corner. At a shot
  #   that it only heard it stands and aims;
  # - a hunter comes round to there, out of sight of it where that is not too far.
  #
  # Any of them turns round when it is hurt by somebody it has neither seen nor heard.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Conduct
  alias Tactics.Sim.Pathfinder
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Planner

  @type memory :: %{
          # Its own health in the turn before
          health: pos_integer,
          # Whether it turned because it was hurt, and has noticed nobody and not given up since
          turned: boolean,
          # Where it saw an enemy last, or heard a shot from, until it forgets
          target: Board.tile() | nil,
          # Whether it only heard it
          by_ear: boolean,
          # Turns since then, or since it was hurt last if it turned
          quiet: non_neg_integer,
          # Hunters: where it stood in the turn before, if it was after somebody
          chased_from: Board.tile() | nil,
          # Patrols: the waypoint that it goes to
          waypoint: non_neg_integer,
          # Patrols: where it fell back to, and the corner that it aims at from there
          hold: %{tile: Board.tile(), corner: Board.tile()} | nil
        }

  @spec plan(Percept.t(), memory | nil) :: {Plan.t(), memory}
  def plan(percept, memory) do
    %{self: self} = percept
    memory = memory || fresh(self)
    hurt? = self.health < memory.health
    memory = %{memory | health: self.health}

    {run, memory} =
      if hurt? and percept.heard == [] and not saw_anybody?(percept),
        do: turn(percept, memory),
        else: act(percept, recall(percept, memory))

    {run.plan, memory}
  end

  defp fresh(self) do
    %{
      health: self.health,
      turned: false,
      target: nil,
      by_ear: false,
      quiet: 0,
      chased_from: nil,
      waypoint: 0,
      hold: nil
    }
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

    {Conduct.aim(percept, Conduct.beside(percept, percept.self.facing, eighths)),
     %{memory | turned: true, target: nil, quiet: 0, chased_from: nil, hold: nil}}
  end

  defp recall(percept, memory) do
    case {last_seen(percept), last_heard(percept)} do
      {nil, nil} when memory.target == nil and not memory.turned ->
        memory

      {nil, nil} ->
        memory = %{memory | quiet: memory.quiet + 1}
        if forgets?(percept, memory), do: %{memory | turned: false, target: nil, quiet: 0, hold: nil}, else: memory

      {nil, tile} ->
        %{memory | turned: false, target: tile, by_ear: true, quiet: 0}

      {tile, _} ->
        %{memory | turned: false, target: tile, by_ear: false, quiet: 0}
    end
  end

  # A hunter who noticed an enemy first has to get to where that was, or as near as it can.
  defp forgets?(percept, memory) do
    %{self: self, constants: constants} = percept

    memory.quiet >= constants.hostile_forget_turns and
      (self.kind != :hunter or memory.turned or self.tile == memory.chased_from)
  end

  # Where an enemy was seen last in the turn just played. Among several, one in sight now,
  # then the latest, the nearest, and the lowest number.
  defp last_seen(percept) do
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

  # Where the last shot came from that it heard, and the nearest one if there were several.
  defp last_heard(percept) do
    %{self: self, heard: heard} = percept

    case Enum.min_by(heard, &{-&1.step, Board.distance_squared(self.tile, &1.tile), &1.tile}, fn -> nil end) do
      nil -> nil
      noise -> noise.tile
    end
  end

  defp act(percept, %{turned: true} = memory), do: {Conduct.keep(percept), memory}

  defp act(percept, memory) do
    case {percept.self.kind, memory.target} do
      {:sentry, nil} -> {guard(percept), memory}
      {:sentry, target} -> {Conduct.watch(percept, target), memory}
      {:patrol, nil} -> patrol(percept, memory)
      {:patrol, _} -> fight(percept, memory)
      {:hunter, nil} -> {go_home(percept), %{memory | chased_from: nil}}
      {:hunter, target} -> {hunt(percept, target), %{memory | chased_from: percept.self.tile}}
    end
  end

  # Aims the way the post faces.
  defp guard(percept), do: Conduct.aim(percept, Conduct.beside(percept, percept.self.post.facing, 0))

  # Goes for one waypoint a turn, and passes over those on which it sees somebody stand.
  defp patrol(percept, memory) do
    %{self: self, occupied: occupied, constants: constants} = percept
    route = Enum.with_index(self.post.route)

    case next_waypoint(route, memory.waypoint, [self.tile | MapSet.to_list(occupied)]) do
      nil ->
        {guard(percept), memory}

      {tile, index} ->
        {after_it, _} = next_waypoint(route, index, [tile]) || {nil, index}
        {walk(percept, tile, constants.patrol_move, &way_on(percept, &1, after_it)), %{memory | waypoint: index}}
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

    if self.tile == home,
      do: guard(percept),
      else: walk(percept, home, :infinity, fn _ -> Conduct.in_front(self.post) end)
  end

  # Aims along the way that is left, or if there is none at the tile that `arrived` gives.
  defp walk(percept, tile, tile_limit, arrived) do
    {:ok, path} = Planner.path(percept, percept.doors, percept.self.tile, tile)
    Conduct.go(percept, path, tile_limit, &(Enum.at(path, length(&1.path)) || arrived.(&1)))
  end

  # The next tile of the way to a tile, from where a walk ends. A route of one tile goes nowhere.
  defp way_on(percept, walked, nil), do: Planner.ahead(percept, walked)

  defp way_on(percept, walked, tile) do
    {:ok, [next | _]} = Planner.path(percept, walked.doors, walked.tile, tile)
    next
  end

  # At its corner it stays, unless somebody is in view from there whom its cone does not cover.
  defp fight(percept, memory) do
    %{self: self, doors: doors} = percept
    %{target: target, hold: hold} = memory

    cond do
      hold != nil and hold.tile == self.tile and
          (Conduct.covers?(percept, target) or not in_view?(percept, target, doors, self.tile)) ->
        {Conduct.watch(percept, hold.corner), memory}

      memory.by_ear ->
        {Conduct.watch(percept, target), %{memory | hold: nil}}

      true ->
        fall_back(percept, memory)
    end
  end

  defp fall_back(percept, memory) do
    %{self: self, doors: doors} = percept
    %{target: target} = memory

    case way_out(percept, target) do
      nil ->
        {Conduct.watch(percept, target), %{memory | hold: nil}}

      # Nobody at that place can see it where it stands.
      [] ->
        corner = corner(percept, doors, self.tile, target)
        {Conduct.watch(percept, corner), %{memory | hold: %{tile: self.tile, corner: corner}}}

      way ->
        walked = Planner.walk(percept, way)
        corner = corner(percept, walked.doors, walked.tile, target)
        {Planner.finish(percept, walked, corner), %{memory | hold: %{tile: walked.tile, corner: corner}}}
    end
  end

  # To the nearest tile that cannot be seen from there, and the furthest from there among equals.
  defp way_out(percept, target) do
    %{self: self, constants: constants, board: board, doors: doors, occupied: occupied} = percept
    limits = {min(constants.patrol_move, constants.move_max), constants.steps_per_turn}

    board
    |> Pathfinder.nearest(doors, occupied, self.tile, limits, &(not in_view?(percept, target, &1, &2)))
    |> Enum.min_by(
      fn way ->
        tile = List.last(way, self.tile)
        {-Board.distance_squared(target, tile), tile}
      end,
      fn -> nil end
    )
  end

  # What to aim at from a tile that is out of view of the target: where somebody who comes from
  # there leaves its view. That is the corner, seen from the other side. If the way goes round
  # more than one, it is the last tile of it, and without a way the direction has to do.
  defp corner(percept, doors, tile, target) do
    %{gun: gun} = percept

    corner =
      case Planner.path(percept, doors, tile, target) do
        {:ok, [next | _] = path} ->
          corner = Enum.find(path, &in_view?(percept, target, doors, &1))
          if in_view?(percept, tile, doors, corner), do: corner, else: next

        {:error, :no_path} ->
          target
      end

    Conduct.towards(tile, corner, gun.range)
  end

  defp in_view?(percept, target, doors, tile) do
    Board.sees?(percept.board, doors, target, tile, percept.constants.sight_range)
  end

  # Stands if the enemy is in sight and in range of its gun.
  defp hunt(percept, target) do
    %{self: self, gun: gun, enemies: enemies} = percept
    in_range? = Enum.any?(enemies, &(&1.tile == target)) and Board.within?(self.tile, target, gun.range)

    if in_range?,
      do: Conduct.watch(percept, target),
      else: Conduct.approach(percept, way_round(percept, target), target)
  end

  # A way on which it cannot be seen from the target, as far as there is one worth going.
  defp way_round(percept, target) do
    %{self: self, board: board, doors: doors, occupied: occupied, constants: constants} = percept

    exposed =
      for tile <- Board.around(board, target, constants.sight_range),
          Board.walkable?(board, tile),
          in_view?(percept, target, doors, tile),
          into: MapSet.new(),
          do: tile

    exposed = {exposed, constants.hunter_detour_steps}

    with :error <- Pathfinder.hidden_path(board, doors, occupied, exposed, self.tile, target),
         :error <- Pathfinder.hidden_path(board, doors, MapSet.new(), exposed, self.tile, target) do
      {:error, :no_path}
    end
  end
end
