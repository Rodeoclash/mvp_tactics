defmodule Tactics.Sim.Bot do
  @moduledoc false
  # A bot on a squad. It plans from the percept of its squad, which is what a player in its
  # place would plan from, from its memory of a shot that the squad heard, and from what those of
  # the squad who plan before it are going to do: the players, and the bots with lower numbers. As
  # long as no player has planned anything, it is not told of them, and plans as if there were none.
  #
  # - With an enemy in sight that it could shoot at from where it stands, it stands and aims.
  # - With one that the squad knows of, or a shot that it heard, it goes towards that place until
  #   it could shoot there, and aims.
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

  @type memory :: %{
          # Where the last shot came from that the squad heard, until the bot forgets
          heard: Board.tile() | nil,
          # Turns since then
          quiet: non_neg_integer,
          # Where it leads the squad, and where it has led it in this round. Nothing for who follows
          goal: Board.tile() | nil,
          been: [Board.tile()]
        }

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
    memory = recall(percept, memory || %{heard: nil, quiet: 0, goal: nil, been: []})

    case {in_reach(percept), last_known(percept, memory)} do
      {nil, nil} -> go_along(percept, memory, before, tour)
      {nil, tile} -> {approach(percept, tile, before), memory}
      {tile, _} -> {Conduct.watch(percept, tile), memory}
    end
  end

  # A shot counts only if the squad sees nobody.
  defp recall(percept, memory) do
    %{self: self, constants: constants, heard: heard} = percept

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
  # is always one. If that way gets in the way of somebody, to another tile from which it could.
  defp approach(percept, target, before) do
    %{self: self, board: board, open: open, gun: gun, occupied: occupied} = percept
    shoots_from? = &Board.sees?(board, &1, &2, target, gun.range)

    if shoots_from?.(open, self.tile) do
      Conduct.watch(percept, target)
    else
      # It keeps off the tiles on which the others are going to end.
      ends = for mate <- before, into: occupied, do: mate.run.tile

      case Planner.path(%{percept | occupied: ends}, open, self.tile, target) do
        {:ok, path} ->
          way = path |> until_clear(percept, target, open) |> give_way(percept, before, target, shoots_from?)
          go_and_aim(percept, way, target)

        {:error, :no_path} ->
          Conduct.watch(percept, target)
      end
    end
  end

  defp go_and_aim(percept, [], target), do: Conduct.watch(percept, target)

  defp go_and_aim(percept, way, target) do
    Conduct.go(percept, way, &Conduct.towards(&1.tile, target, percept.gun.range))
  end

  # The way itself if it gets in the way of nobody who has planned already, or else another one.
  defp give_way(way, percept, before, target, fits?) do
    clear? = before |> Traffic.new(percept.constants.steps_per_turn) |> Traffic.clear?(percept, way)
    if clear?, do: way, else: way_round(percept, before, target, fits?)
  end

  # A door on the way is open once the bot has come to it.
  defp until_clear([tile | rest], percept, target, open) do
    open = MapSet.put(open, tile)

    if Board.sees?(percept.board, open, tile, target, percept.gun.range),
      do: [tile],
      else: [tile | until_clear(rest, percept, target, open)]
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
  # Empty only if all of them can be seen from here.
  defp next_way(percept, memory, tour, round) do
    on_its_way? = memory.goal != nil and memory.goal in [tour.other, tour.own | tour.posts]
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

  # The start of the other squad, then the posts, the nearest first, and then its own start.
  defp next_goal(percept, memory, tour) do
    posts = tour.posts -- memory.been

    cond do
      tour.other != nil and tour.other not in memory.been -> tour.other
      posts != [] -> Enum.min_by(posts, &{Board.distance_squared(percept.self.tile, &1), &1})
      tour.own not in memory.been -> tour.own
      true -> nil
    end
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
    %{self: self, board: board, open: open, occupied: occupied, constants: constants} = percept
    # Of those who have planned it knows where they are in each step.
    avoid = MapSet.difference(occupied, MapSet.new(before, & &1.tile))

    case before |> Traffic.new(constants.steps_per_turn) |> Traffic.ways(percept, avoid, fits?) do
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
