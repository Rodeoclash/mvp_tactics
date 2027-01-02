defmodule Tactics.Sim.Bot do
  @moduledoc false
  # A bot on a squad. It plans from the percept of its squad, which is what a player in its
  # place would plan from, from its memory of a shot that the squad heard, and from what those of
  # the squad who plan before it are going to do: the players, and the bots with lower numbers. As
  # long as no player has planned anything, it is not told of them, and plans as if there were none.
  #
  # - Hurt, and in view of an enemy, it backs off out of its sight.
  # - With an enemy in sight that it could shoot at from where it stands, it stands and aims.
  # - With one that the squad knows of, or a shot that it heard, it lets it come if it is near or on
  #   its way, and otherwise closes in: to cover or a corner from which it could shoot there, or out
  #   of sight of that place until there is one. It never walks so far that it is not armed in the
  #   same turn, and it spreads out from those who have planned. Hurt, it first stays where it is for
  #   as long as it remembers an enemy, so that somebody who is after it has to come to it.
  # - Otherwise it goes with its squad: near to where the nearest player will be, or without a
  #   player the first bot, and aims a way that nobody else covers. The first bot of a squad without
  #   a player leads it round the places where others may be.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Conduct
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.Pathfinder
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Rules
  alias Tactics.Sim.Traffic

  # How far away from whom it follows it stays, in tiles.
  @near 2
  # How many tiles it walks at most for a better place to wait for an enemy.
  @shift 2

  @type memory :: %{
          # Where the last shot came from that the squad heard, until the bot forgets
          heard: Board.tile() | nil,
          # Turns since then
          quiet: non_neg_integer,
          # Where each enemy was seen last, and whether it had come closer to the squad by then
          seen: %{pos_integer => %{tile: Board.tile(), coming: boolean}},
          # For how many turns it has stayed, hurt, with an enemy that it knows of, since it backed off
          rested: non_neg_integer,
          # Where it leads the squad, and where it has led it in this round. Nothing for who follows
          goal: Board.tile() | nil,
          been: [Board.tile()]
        }

  # Where an enemy is, or was. It is `fresh` until the bot would forget it, and after that only a
  # place to look at: nobody is waited for there
  @typep place :: %{tile: Board.tile(), fresh: boolean, coming: boolean}

  @typedoc "Somebody of the squad who has planned the turn already"
  @type mate :: %{
          id: pos_integer,
          kind: :player | :bot,
          # Where it stands now
          tile: Board.tile(),
          gun: Rules.gun(),
          run: Planner.run()
        }

  @doc """
  `before` are the players of the squad and then the bots that planned before this one. `tour` has
  the places to lead the squad to if there are no players in `before`.
  """
  @spec plan(Percept.t(), memory | nil, before :: [mate], tour :: Knowledge.tour() | nil) :: {Planner.run(), memory}
  def plan(percept, memory, before, tour) do
    memory = recall(percept, memory || %{heard: nil, quiet: 0, seen: %{}, rested: 0, goal: nil, been: []})
    target = in_reach(percept)
    threat = if hurt?(percept), do: threat(percept)
    place = last_known(percept, memory)

    cond do
      target != nil ->
        {Conduct.watch(percept, target), memory}

      threat != nil ->
        {back_off(percept, threat, before), %{memory | rested: 0}}

      place == nil or (hurt?(percept) and not place.fresh) ->
        go_along(percept, memory, before, tour)

      true ->
        go_for(percept, memory, place, before)
    end
  end

  defp hurt?(percept), do: percept.self.health <= percept.constants.bot_retreat_health

  # Towards a place where an enemy is known to be or to have been, or not.
  defp go_for(percept, memory, place, before) do
    cond do
      hurt?(percept) and memory.rested < percept.constants.hostile_forget_turns ->
        {stay(percept, place), %{memory | rested: memory.rested + 1}}

      # Another cone would have to arm.
      Conduct.covers?(percept, place.tile) ->
        {Conduct.keep(percept), memory}

      comes?(percept, place) ->
        {let_come(percept, place, before), memory}

      true ->
        {close_in(percept, place, before), memory}
    end
  end

  # A shot counts only if the squad sees nobody.
  defp recall(percept, memory) do
    %{self: self, constants: constants, heard: heard} = percept
    memory = %{memory | seen: Map.new(percept.sightings, &track(percept, &1, memory.seen))}

    cond do
      saw_anybody?(percept) ->
        %{memory | heard: nil}

      heard != [] ->
        %{tile: tile} = Enum.min_by(heard, &{-&1.step, Board.distance_squared(self.tile, &1.tile), &1.tile})
        %{memory | heard: tile, quiet: 0}

      memory.heard != nil and memory.quiet + 1 < constants.hostile_forget_turns ->
        %{memory | quiet: memory.quiet + 1}

      true ->
        %{memory | heard: nil}
    end
  end

  # It is coming if it was seen closer to the squad than the time before. One that left its tile
  # unseen, in the first step of a turn, has no later sighting, and what was known of it stands.
  defp track(percept, {id, sighting}, seen) do
    %{tile: tile, step: step} = sighting

    coming =
      case seen do
        %{^id => %{tile: ^tile, coming: coming}} -> coming and (step == 0 or sighting.turn < percept.turn - 1)
        %{^id => %{tile: earlier}} -> to_squad(percept, tile) < to_squad(percept, earlier)
        _ -> false
      end

    {id, %{tile: tile, coming: coming}}
  end

  defp to_squad(percept, tile) do
    [percept.self | percept.mates] |> Enum.map(&Board.distance_squared(&1.tile, tile)) |> Enum.min()
  end

  # In the turn just played.
  defp saw_anybody?(percept) do
    Enum.any?(percept.sightings, fn {_, sighting} -> sighting.turn == percept.turn - 1 end)
  end

  # The nearest enemy whom it could shoot at if it turned. That the squad sees somebody is not
  # enough: there may be a wall between that one and the bot.
  defp in_reach(percept) do
    %{self: self, board: board, open: open, gun: gun, enemies: enemies} = percept

    enemies
    |> Enum.filter(&Board.sees?(board, open, self.tile, &1.tile, gun.range))
    |> nearest(self)
  end

  # The nearest enemy in sight that has the bot in view, as it was facing when it was seen last.
  defp threat(percept) do
    %{self: self, board: board, open: open, constants: constants} = percept

    percept.enemies
    |> Enum.filter(&Rules.sees?(constants, board, open, percept.sightings[&1.id], self.tile))
    |> nearest(self)
  end

  # An enemy in sight, then a shot that was heard, and then the latest place where one was seen.
  @spec last_known(Percept.t(), memory) :: place | nil
  defp last_known(percept, memory) do
    %{self: self, enemies: enemies, sightings: sightings, turn: turn, constants: constants} = percept

    case nearest_one(enemies, self) || seen_last(self, sightings, turn - 1) do
      %{id: id, tile: tile} ->
        %{tile: tile, fresh: true, coming: memory.seen[id].coming}

      nil when memory.heard != nil ->
        %{tile: memory.heard, fresh: true, coming: false}

      nil ->
        case seen_last(self, sightings, 0) do
          nil ->
            nil

          %{id: id, tile: tile} ->
            fresh = turn - sightings[id].turn <= constants.hostile_forget_turns
            %{tile: tile, fresh: fresh, coming: memory.seen[id].coming}
        end
    end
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
      {id, sighting} -> %{id: id, tile: sighting.tile}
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

  # To the nearest tile that the enemy does not see, as far as a turn allows. Without one it fights.
  defp back_off(percept, enemy, before) do
    hidden? = fn open, tile -> not Conduct.in_view?(percept, enemy, open, tile) end

    case before
         |> Traffic.new(percept.constants.steps_per_turn)
         |> Traffic.ways(percept, avoid(percept, before), hidden?) do
      {:fit, ways} ->
        way =
          Enum.min_by(ways, fn way ->
            tile = List.last(way)
            {beside_mate?(before, tile), -Board.distance_squared(tile, enemy), tile}
          end)

        go_and_aim(percept, way, %{tile: enemy})

      {:others, _} ->
        Conduct.watch(percept, enemy)
    end
  end

  defp stay(percept, place), do: go_and_aim(percept, [], place)

  defp comes?(percept, place) do
    place.fresh and (place.coming or close?(percept, place.tile, percept.constants.bot_hold_range))
  end

  # By walking.
  defp close?(percept, tile, steps) do
    %{self: self, board: board, open: open} = percept

    Board.distance_squared(self.tile, tile) <= 2 * steps * steps and
      Pathfinder.nearest(board, open, MapSet.new(), self.tile, {steps, steps}, fn _, to -> to == tile end) != []
  end

  # Without a line to the place from nearby, it waits out of its sight if it can.
  defp let_come(percept, place, before) do
    stops = percept |> stops(place, before) |> Enum.filter(&(length(&1.way) <= @shift))
    stop = best_line(percept, place, before, stops) || best_hidden(percept, place, before, stops)
    go_and_aim(percept, stop.way, place)
  end

  defp best_hidden(percept, place, before, stops) do
    Enum.min_by(
      stops,
      &{Conduct.in_view?(percept, place.tile, &1.open, &1.tile), beside_mate?(before, &1.tile), &1.steps, &1.tile},
      fn -> %{way: []} end
    )
  end

  defp close_in(percept, place, before) do
    stops = stops(percept, place, before)
    stop = best_line(percept, place, before, stops) || come_round(percept, place, before, stops)
    go_and_aim(percept, stop.way, place)
  end

  # Where it can end its move and have its cone armed in the last step of the turn.
  defp stops(percept, place, before) do
    %{self: self, board: board, open: open, gun: gun, constants: constants} = percept
    %{steps_per_turn: steps, move_max: move_max} = constants
    {x, y} = self.tile

    exposed =
      for to_y <- (y - move_max)..(y + move_max),
          to_x <- (x - move_max)..(x + move_max),
          tile = {to_x, to_y},
          Board.walkable?(board, open, tile),
          Conduct.in_view?(percept, place.tile, open, tile),
          into: MapSet.new(),
          do: tile

    before |> Traffic.new(steps) |> Traffic.stops(percept, avoid(percept, before), exposed, steps - gun.arm - 1)
  end

  # The best tile from which it could shoot at the place: in cover from there, or else at a corner,
  # or else any. Of those, one that is not next to where another of the squad ends, from which the
  # place is not covered from the same side already, and that takes the fewest steps.
  defp best_line(percept, place, before, stops) do
    %{board: board, gun: gun} = percept
    %{tile: target} = place

    lines =
      stops
      |> Enum.uniq_by(& &1.tile)
      |> Enum.filter(&(&1.tile != target and Board.sees?(board, &1.open, &1.tile, target, gun.range)))

    in_cover = Enum.filter(lines, &Board.cover?(board, target, &1.tile))
    best = if in_cover == [], do: Enum.filter(lines, &corner?(percept, target, &1)), else: in_cover
    sides = sides(percept, target, before)

    Enum.min_by(
      if(best == [], do: lines, else: best),
      fn %{tile: tile, steps: steps} ->
        same_side? = Board.direction(target, tile) in sides
        {beside_mate?(before, tile), same_side?, steps, Board.distance_squared(tile, target), tile}
      end,
      fn -> nil end
    )
  end

  # One step from a tile that cannot be seen from the place.
  defp corner?(percept, target, stop) do
    %{tile: tile, open: open} = stop

    Enum.any?(Board.directions(), fn direction ->
      case Board.step(percept.board, open, tile, direction) do
        {:enter, next} -> not Conduct.in_view?(percept, target, open, next)
        _ -> false
      end
    end)
  end

  # From where the cones of those who have planned cover the place.
  defp sides(percept, target, before) do
    %{constants: constants, board: board} = percept

    for %{gun: gun, run: %{cone: %{target: aim}, tile: tile, open: open}} <- before,
        tile != target and Rules.in_cone?(constants, board, open, gun, tile, aim, target),
        do: Board.direction(target, tile)
  end

  # Towards the place by the way with the fewest tiles in its sight, to one that is not. If there
  # is none that gets it closer it waits, and goes on in the open once the enemy would have left.
  defp come_round(percept, place, before, stops) do
    %{self: self, board: board, open: open, constants: constants} = percept
    extra = constants.bot_detour_steps
    exposure = {&Conduct.in_view?(percept, place.tile, open, &1), extra}
    costs = Pathfinder.hidden_costs(board, open, MapSet.new(), exposure, self.tile, place.tile)
    nearer = Enum.filter(stops, &(is_map_key(costs, &1.tile) and costs[&1.tile] < costs[self.tile]))
    hidden = Enum.reject(nearer, &Conduct.in_view?(percept, place.tile, &1.open, &1.tile))

    case if(hidden == [] and not place.fresh, do: nearer, else: hidden) do
      [] ->
        best_hidden(percept, place, before, stops)

      ahead ->
        Enum.min_by(ahead, fn stop ->
          left = costs[stop.tile]
          {beside_mate?(before, stop.tile), stop.steps + extra * stop.exposed + left, left, stop.tile}
        end)
    end
  end

  defp beside_mate?(before, tile), do: Enum.any?(before, &(Board.distance_squared(&1.run.tile, tile) <= 2))

  # Aims at the place, or if that is out of sight at where somebody coming from there would appear.
  defp go_and_aim(percept, way, place) do
    aim = fn open, from ->
      if Conduct.in_view?(percept, place.tile, open, from),
        do: place.tile,
        else: Conduct.corner(percept, open, from, place.tile)
    end

    if way == [],
      do: Conduct.watch(percept, aim.(percept.open, percept.self.tile)),
      else: Conduct.go(percept, way, &Conduct.towards(&1.tile, aim.(&1.open, &1.tile), percept.gun.range))
  end

  defp go_along(percept, memory, before, tour) do
    players = Enum.filter(before, &(&1.kind == :player))

    case nearest_one(players, percept.self) || List.first(before) do
      nil -> lead(percept, memory, tour)
      leader -> {look_around(percept, way_near(percept, leader.run, before), before), memory}
    end
  end

  # As far as a move goes, and aims along the way that is left.
  defp lead(percept, memory, tour) do
    case next_way(percept, memory, tour, :first_round) do
      {[], memory} -> {look_around(percept, [], []), memory}
      {path, memory} -> {Conduct.go(percept, path, &along(percept, path, &1)), memory}
    end
  end

  # To the goal, or to the next one if it has got there. After the last one the round begins again.
  # Empty only if all of them can be seen from here, or cannot be walked to.
  defp next_way(percept, memory, tour, round) do
    on_its_way? = memory.goal != nil and memory.goal in [tour.own | tour.others ++ tour.posts]
    goal = if on_its_way?, do: memory.goal, else: next_goal(percept, memory, tour)

    case {goal, round} do
      {nil, :first_round} ->
        next_way(percept, %{memory | goal: nil, been: []}, tour, :second_round)

      {nil, :second_round} ->
        {[], %{memory | goal: nil, been: []}}

      _ ->
        case way_to(percept, goal) do
          [] -> next_way(percept, %{memory | goal: nil, been: [goal | memory.been]}, tour, round)
          path -> {path, %{memory | goal: goal}}
        end
    end
  end

  # The starts of the other squads, then the posts, of both the nearest first, and then its own start.
  defp next_goal(percept, memory, tour) do
    left = Enum.find([tour.others, tour.posts, [tour.own]], [], &(&1 -- memory.been != []))
    Enum.min_by(left -- memory.been, &{Board.distance_squared(percept.self.tile, &1), &1}, fn -> nil end)
  end

  # Empty if it has got there, for which it is enough to see the tile, or if there is no way.
  defp way_to(percept, goal) do
    %{self: %{tile: tile}, board: board, open: open, constants: constants} = percept

    if Board.within?(tile, goal, @near) or Board.sees?(board, open, tile, goal, constants.sight_range) do
      []
    else
      case Planner.path(percept, open, tile, goal) do
        {:ok, path} -> path
        {:error, :no_path} -> []
      end
    end
  end

  defp along(percept, path, walked) do
    case Enum.at(path, length(walked.path)) do
      nil -> widest_view(percept, walked, [])
      next -> Board.ahead(percept.board, walked.tile, Board.direction(walked.tile, next), percept.gun.range)
    end
  end

  # To the nearest tile that is near to where somebody will be, or as far that way as a turn allows.
  # Empty if it is on one that it can stay on.
  defp way_near(percept, run, before) do
    near = near(percept.board, run)
    way_round(percept, before, run.tile, fn _, tile -> tile != run.tile and MapSet.member?(near, tile) end)
  end

  # The way to the nearest tile that `fits?`, or else as far towards `target` as a turn allows,
  # that gets in the way of nobody who has planned already.
  defp way_round(percept, before, target, fits?) do
    %{self: self, board: board, open: open, constants: constants} = percept

    case before |> Traffic.new(constants.steps_per_turn) |> Traffic.ways(percept, avoid(percept, before), fits?) do
      {:fit, ways} ->
        Enum.min_by(ways, fn way ->
          tile = List.last(way, self.tile)
          {Board.distance_squared(tile, target), tile}
        end)

      {:others, places} ->
        costs = Pathfinder.costs(board, open, MapSet.new(), self.tile, target)
        # An atom is more than any number: of places that are further away the nearest will do.
        {_, way} = Enum.min_by(places, fn {tile, _} -> Map.get(costs, tile, :further) end, fn -> {nil, []} end)
        way
    end
  end

  # Of those who have planned it knows where they are in each step.
  defp avoid(percept, before), do: MapSet.difference(percept.occupied, MapSet.new(before, & &1.tile))

  # By the tiles that one walks, so not behind a wall, and no further in a straight line either.
  defp near(board, run) do
    Enum.reduce(1..@near//1, MapSet.new([run.tile]), fn _, tiles ->
      for from <- tiles,
          direction <- Board.directions(),
          {:enter, tile} <- [Board.step(board, run.open, from, direction)],
          Board.within?(tile, run.tile, @near),
          into: tiles,
          do: tile
    end)
  end

  # Goes along a path, and aims the way in which its cone covers most that no other cone covers.
  # Who stays keeps its cone as long as nobody else covers that way.
  defp look_around(percept, path, before) do
    %{self: self} = percept
    cones = for %{run: %{cone: %{} = cone}} = mate <- before, do: {mate.gun, mate.run.tile, cone.target}

    if path == [] and self.cone != nil and not watched?(cones, self.tile, self.cone.target),
      do: Conduct.keep(percept),
      else: Conduct.go(percept, path, &widest_view(percept, &1, cones))
  end

  # Of the 8 ways, apart from those that cones point already, the one in which a cone would cover
  # most that is new.
  defp widest_view(percept, walked, cones) do
    %{board: board, gun: gun} = percept

    targets =
      for direction <- Board.directions(),
          target = Board.ahead(board, walked.tile, direction, gun.range),
          target != nil,
          do: target

    targets
    |> Enum.reject(&watched?(cones, walked.tile, &1))
    # With a cone every way there is nothing left to choose by but the view.
    |> then(&if(&1 == [], do: targets, else: &1))
    |> Enum.max_by(&new_tiles(percept, walked, &1, cones), fn -> nil end)
  end

  # Whether a cone points the way from one tile to another, wherever its owner stands.
  defp watched?(cones, {x, y}, {tx, ty}) do
    Enum.any?(cones, fn {gun, {ox, oy} = from, target} ->
      Rules.in_wedge?(gun.cone, from, target, {ox + tx - x, oy + ty - y})
    end)
  end

  defp new_tiles(percept, walked, target, cones) do
    %{constants: constants, board: board, gun: gun} = percept

    constants
    |> Rules.cone_tiles(board, walked.open, gun, walked.tile, target)
    |> Enum.count(fn tile ->
      not Enum.any?(cones, fn {gun, from, aim} -> Rules.in_wedge?(gun.cone, from, aim, tile) end)
    end)
  end
end
