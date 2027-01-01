defmodule Tactics.Sim.Planner do
  @moduledoc false
  # Turns orders into a plan for every step, and a plan into a preview.

  import Tactics.Sim.Plan, only: [is_width: 1]

  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Rules

  @doc """
  Works through the orders of a draft. `tile_limit` is the most tiles to walk in all.

  In the result, `steps` has an entry for each step of the turn, `orders` one for each
  order, and `cones` every cone that is up at some time, all in order.
  """
  @spec compile(Percept.t(), draft :: term, tile_limit :: pos_integer | :infinity) :: {:ok, map} | {:error, atom}
  def compile(percept, draft, tile_limit \\ :infinity) do
    with {:ok, hold, orders} <- parse(draft),
         hold = hold and waits_first?(orders, percept.self.tile),
         {:ok, points} <- Plan.points(percept.constants, percept.self, hold),
         run = start(percept, hold, points, tile_limit),
         {:ok, run} <- follow(orders, percept, run) do
      run = run |> wait(run.steps_left) |> end_cone(nil)
      steps = Enum.reverse(run.steps)

      {:ok,
       %{
         plan: %{"hold" => hold, "steps" => Enum.map(steps, & &1.step)},
         start_points: points,
         steps: steps,
         orders: Enum.reverse(run.orders),
         cones: Enum.reverse(run.cones),
         tile: run.tile,
         facing: run.facing,
         doors: run.doors,
         points: run.points
       }}
    end
  end

  defp parse(%{"hold" => hold, "orders" => orders}) when is_boolean(hold) and is_list(orders), do: {:ok, hold, orders}
  defp parse(_), do: {:error, :invalid_draft}

  # A walk to where one stands takes no step, so the order after it decides.
  defp waits_first?([[walk, [x, y]] | rest], {x, y} = tile) when walk in ["go", "sprint"], do: waits_first?(rest, tile)
  defp waits_first?(orders, _tile), do: orders == [] or hd(orders) == ["wait"]

  defp start(percept, hold, points, tile_limit) do
    %{constants: constants, self: self, doors: doors} = percept

    %{
      tile: self.tile,
      facing: self.facing,
      doors: doors,
      points: points,
      bank: self.bank,
      steps_left: constants.steps_per_turn,
      tiles_left: tile_limit,
      order: 0,
      steps: [],
      orders: [],
      cones: [],
      cone: if(hold, do: Map.merge(self.cone, %{from_step: 1, doors: doors, tile: self.tile, facing: self.facing}))
    }
  end

  defp follow([], _percept, run), do: {:ok, run}

  defp follow([order | rest], percept, run) do
    with {:ok, run, complete?} <- order(order, percept, run) do
      taken = Enum.count(run.steps, &(&1.order == run.order))
      result = %{steps: taken, complete: complete?}
      follow(rest, percept, %{run | order: run.order + 1, orders: [result | run.orders]})
    end
  end

  defp order(["go", tile], percept, run), do: travel(tile, percept, run, false)
  defp order(["sprint", tile], percept, run), do: travel(tile, percept, run, true)

  defp order(["wait"], _percept, run) do
    if run.steps_left == 0, do: {:error, :no_steps_left}, else: {:ok, wait(run, 1), true}
  end

  defp order(["face", target], percept, run) do
    with {:ok, tile} <- parse_tile(percept, target),
         :ok <- check_not_own(run, tile),
         :ok <- check_left(run, 1, Plan.cost(percept.constants, ["face", target])) do
      {:ok, act(%{run | facing: Board.direction(run.tile, tile)}, percept, ["face", target]), true}
    end
  end

  defp order(["overwatch", target, width], percept, run) when is_width(width) do
    setup = Rules.setup(percept.constants, width)

    with {:ok, tile} <- parse_tile(percept, target),
         :ok <- check_not_own(run, tile),
         :ok <- check_arc(percept, run, tile),
         :ok <- check_left(run, setup, setup) do
      run = Enum.reduce(1..setup, run, &act(&2, percept, ["overwatch", target, width, &1]))

      cone =
        Map.merge(Map.take(run, [:tile, :facing, :doors]), %{
          target: tile,
          width: width,
          from_step: next_step(percept, run)
        })

      {:ok, %{run | cone: cone}, true}
    end
  end

  defp order(["shot", target], percept, run) do
    with {:ok, tile} <- parse_tile(percept, target),
         :ok <- check_not_own(run, tile),
         :ok <- if(Board.within?(run.tile, tile, percept.constants.weapon_range), do: :ok, else: {:error, :out_of_range}),
         :ok <- check_arc(percept, run, tile),
         :ok <- check_left(run, 1, 1) do
      {:ok, act(run, percept, ["shot", target]), true}
    end
  end

  defp order(_, _percept, _run), do: {:error, :invalid_draft}

  defp parse_tile(percept, [x, y]) when is_integer(x) and is_integer(y) do
    if Board.inside?(percept.board, {x, y}), do: {:ok, {x, y}}, else: {:error, :outside_map}
  end

  defp parse_tile(_percept, _), do: {:error, :invalid_draft}

  defp check_not_own(run, tile), do: if(run.tile == tile, do: {:error, :own_tile}, else: :ok)

  defp check_arc(percept, run, tile) do
    if Rules.faces?(percept.constants, run, tile), do: :ok, else: {:error, :out_of_arc}
  end

  defp check_left(run, steps, points) do
    cond do
      run.steps_left < steps -> {:error, :no_steps_left}
      run.points < points -> {:error, :not_enough_points}
      true -> :ok
    end
  end

  defp travel(target, percept, run, sprint?) do
    with {:ok, tile} <- parse_tile(percept, target) do
      cond do
        not Board.walkable?(percept.board, tile) ->
          {:error, :not_walkable}

        tile == run.tile or exhausted?(run) ->
          {:ok, run, tile == run.tile}

        true ->
          set_out(tile, percept, run, sprint?)
      end
    end
  end

  defp set_out(tile, percept, run, sprint?) do
    with {:ok, path} <- path(percept, run, tile) do
      run = walk(path, percept, run, sprint?)
      {:ok, run, run.tile == tile}
    end
  end

  # Somebody who stands in the only way may well be gone by then, so rather than refuse, the
  # way leads through.
  defp path(percept, run, tile) do
    with :error <- Pathfinder.path(percept.board, run.doors, percept.occupied, run.tile, tile),
         :error <- Pathfinder.path(percept.board, run.doors, MapSet.new(), run.tile, tile) do
      {:error, :no_path}
    end
  end

  # An atom is greater than any number, so a limit of `:infinity` is never used up.
  defp exhausted?(run), do: run.steps_left == 0 or run.points == 0 or run.tiles_left == 0

  defp walk([], _percept, run, _sprint?), do: run

  defp walk([tile | rest] = path, percept, run, sprint?) do
    closed? = &Board.closed_door?(percept.board, run.doors, &1)

    cond do
      exhausted?(run) ->
        run

      closed?.(tile) ->
        direction = direction(run.tile, tile)
        run = act(%{run | doors: MapSet.put(run.doors, tile), facing: direction}, percept, ["open", to_list(direction)])
        walk(path, percept, run, sprint?)

      sprint? and run.bank > 0 and run.tiles_left > 1 and rest != [] and not closed?.(hd(rest)) ->
        [second | rest] = rest
        facing = direction(tile, second)
        step = ["sprint", [to_list(direction(run.tile, tile)), to_list(facing)]]
        walk(rest, percept, act(%{run | bank: run.bank - 1, facing: facing}, percept, step, [tile, second]), sprint?)

      true ->
        facing = direction(run.tile, tile)
        walk(rest, percept, act(%{run | facing: facing}, percept, ["move", to_list(facing)], [tile]), sprint?)
    end
  end

  # Of two tiles next to each other.
  defp direction({x1, y1}, {x2, y2}), do: {x2 - x1, y2 - y1}

  defp wait(run, count) do
    %{run | steps: List.duplicate(entry(run, ["wait"], []), count) ++ run.steps, steps_left: run.steps_left - count}
  end

  # Anything but waiting takes the cone down. `run` faces already as it does after the step.
  defp act(run, percept, step, path \\ []) do
    run = end_cone(run, length(run.steps))

    tiles_left = if run.tiles_left == :infinity, do: :infinity, else: run.tiles_left - length(path)
    points = run.points - Plan.cost(percept.constants, step)
    run = %{run | points: points, tile: List.last(path, run.tile), tiles_left: tiles_left}
    %{run | steps: [entry(run, step, path) | run.steps], steps_left: run.steps_left - 1}
  end

  defp entry(run, step, path) do
    run
    |> Map.take([:tile, :facing, :points, :bank, :order, :doors])
    |> Map.merge(%{step: step, path: path})
  end

  defp end_cone(%{cone: nil} = run, _to_step), do: run
  # Taken down before it ever was up.
  defp end_cone(%{cone: %{from_step: from}} = run, to_step) when is_integer(to_step) and from > to_step,
    do: %{run | cone: nil}

  defp end_cone(run, to_step), do: %{run | cone: nil, cones: [Map.put(run.cone, :to_step, to_step) | run.cones]}

  defp next_step(percept, run), do: percept.constants.steps_per_turn - run.steps_left + 1

  @doc "What the client shows of a compiled draft."
  @spec preview(Percept.t(), map) :: map
  def preview(percept, run) do
    %{constants: constants, board: board, self: self} = percept
    sees = Rules.tiles_in_sight(constants, board, run.doors, run)

    %{
      start: %{
        tile: to_list(self.tile),
        facing: to_list(self.facing),
        points: run.start_points,
        bank: self.bank
      },
      upkeep: constants.points_per_turn - run.start_points,
      steps: run.steps |> Enum.with_index(1) |> Enum.map(&preview_step(percept, run, &1)),
      orders: run.orders,
      banks: min(run.points, constants.bank_max),
      cones:
        Enum.map(run.cones, fn cone ->
          tiles = Rules.cone_tiles(constants, board, cone.doors, cone, Map.take(cone, [:target, :width]))

          %{
            target: to_list(cone.target),
            width: cone.width,
            from_step: cone.from_step,
            to_step: cone.to_step,
            tiles: Enum.map(tiles, &to_list/1)
          }
        end),
      end: %{
        tile: to_list(run.tile),
        facing: to_list(run.facing),
        sees: Enum.map(sees, &to_list/1),
        chances: chances(percept, run, sees)
      }
    }
  end

  defp preview_step(percept, run, {entry, number}) do
    entry.step
    |> Plan.describe()
    |> Map.merge(%{
      step: number,
      order: if(entry.order < length(run.orders), do: entry.order),
      tile: to_list(entry.tile),
      facing: to_list(entry.facing),
      path: Enum.map(entry.path, &to_list/1),
      points: entry.points,
      bank: entry.bank,
      hit_pct: shot_chance(percept, entry)
    })
  end

  defp shot_chance(percept, %{step: ["shot", [x, y]]} = entry) do
    %{constants: constants, board: board} = percept

    if Rules.reaches?(constants, board, entry.doors, entry, {x, y}),
      do: Rules.hit_chance(constants, board, entry.tile, {x, y}, :no),
      else: 0
  end

  defp shot_chance(_percept, _entry), do: nil

  defp chances(percept, run, sees) do
    %{constants: constants, board: board} = percept

    for {x, y} = tile <- sees,
        tile != run.tile,
        Board.within?(run.tile, tile, constants.weapon_range),
        Board.standable?(board, run.doors, tile),
        do: [x, y, Rules.hit_chance(constants, board, run.tile, tile, :no)]
  end

  defp to_list({x, y}), do: [x, y]
end
