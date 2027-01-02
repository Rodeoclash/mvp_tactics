defmodule Tactics.Sim.Planner do
  @moduledoc false
  # Turns a draft into a plan, and works out what becomes of it if nobody gets in the way.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Rules

  @type step :: %{action: String.t(), tile: Board.tile(), facing: Board.direction()}
  # Where a walk leads to, before the aim. The lists have the latest first.
  @type walked :: %{
          tile: Board.tile(),
          facing: Board.direction(),
          open: Board.open(),
          steps: [step],
          path: [Board.tile()],
          # A direction for each tile that the character goes for
          way: [Board.direction()],
          # Where it wants to get to, or nil if it stays
          goal: Board.tile() | nil
        }
  @type run :: %{
          plan: Plan.t(),
          # `path` has the tiles entered, and `steps` counts those that open doors too
          move: %{path: [Board.tile()], steps: pos_integer, complete: boolean} | nil,
          # One for every step of the turn, as it is after it
          steps: [step],
          # `from_step` is the first step in which it is armed, from the start of this turn.
          # `ahead` says that nobody chose the target
          cone: %{target: Board.tile(), from_step: pos_integer, kept: boolean, ahead: boolean} | nil,
          # Where and how the turn ends
          tile: Board.tile(),
          facing: Board.direction(),
          open: Board.open()
        }

  @doc "The plan for a draft. One with a move and no aim aims ahead."
  @spec compile(Percept.t(), draft :: term) :: {:ok, run} | {:error, atom}
  def compile(percept, draft) do
    with {:ok, move, aim} <- parse(draft),
         {:ok, path} <- find_way(percept, move),
         walked = walk(percept, path),
         {:ok, aim} <- parse_aim(percept, walked.tile, aim) do
      if aim == nil and path != [],
        do: {:ok, percept |> finish(walked, ahead(percept, walked)) |> mark_ahead()},
        else: {:ok, finish(percept, walked, aim)}
    end
  end

  defp parse(%{"move" => move, "aim" => aim}), do: {:ok, move, aim}
  defp parse(_), do: {:error, :invalid_draft}

  defp find_way(_percept, nil), do: {:ok, []}

  # Where one stands already is no move.
  defp find_way(percept, target) do
    with {:ok, tile} <- parse_tile(percept, target) do
      if Board.walkable?(percept.board, percept.open, tile),
        do: path(percept, percept.open, percept.self.tile, tile),
        else: {:error, :not_walkable}
    end
  end

  defp mark_ahead(%{cone: nil} = run), do: run
  defp mark_ahead(run), do: put_in(run.cone.ahead, true)

  @doc """
  Walks a path as far as a turn allows, and no further than `tile_limit` tiles. An empty path is
  to stay.
  """
  @spec walk(Percept.t(), [Board.tile()], tile_limit :: pos_integer | :infinity) :: walked
  def walk(percept, path, tile_limit \\ :infinity) do
    %{constants: constants, self: self, open: open} = percept
    start = %{tile: self.tile, facing: self.facing, open: open, steps: [], path: [], way: [], goal: List.last(path)}
    walk_on(path, percept, start, min(constants.move_max, tile_limit))
  end

  @doc """
  The plan that walks there and then aims at a tile, which has to be another one and in range.
  Without an aim, a cone that is up is kept by who stays, and there is none after a move.
  """
  @spec finish(Percept.t(), walked, aim :: Board.tile() | nil) :: run
  def finish(percept, walked, aim) do
    cone = cone(percept, walked, aim)
    run = watch(percept.constants, walked, cone)

    %{
      plan: %{"move" => walked.way |> Enum.reverse() |> Enum.map(&to_list/1), "aim" => aim && to_list(aim)},
      move: move(walked),
      steps: Enum.reverse(run.steps),
      cone: cone,
      tile: run.tile,
      facing: run.facing,
      open: run.open
    }
  end

  defp move(%{goal: nil}), do: nil

  defp move(walked) do
    %{path: Enum.reverse(walked.path), steps: length(walked.steps), complete: walked.tile == walked.goal}
  end

  @doc """
  As far as the gun reaches the way that somebody walked last. There is no such tile for who
  walked up to the edge of a map that has no walls around it.
  """
  @spec ahead(Percept.t(), walked) :: Board.tile() | nil
  def ahead(percept, walked), do: Board.ahead(percept.board, walked.tile, walked.facing, percept.gun.range)

  @doc """
  The way from one tile to another, round those who are known to stand in it. Somebody who
  stands in the only way may well be gone by then, so that one leads through.
  """
  @spec path(Percept.t(), Board.open(), Board.tile(), Board.tile()) :: {:ok, [Board.tile()]} | {:error, :no_path}
  def path(percept, open, from, to) do
    with :error <- Pathfinder.path(percept.board, open, percept.occupied, from, to),
         :error <- Pathfinder.path(percept.board, open, MapSet.new(), from, to) do
      {:error, :no_path}
    end
  end

  @doc """
  Every tile that a move can end on in this turn, in rows from the top. It asks for the way to each
  of them, as a draft does: of two ways that take as many steps, the one that `path/4` prefers may
  have more tiles than a move has, and the other one not.
  """
  @spec reach(Percept.t()) :: [Board.tile()]
  def reach(percept) do
    %{self: %{tile: {x, y} = from}, constants: %{move_max: move_max}, board: board, open: open} = percept

    for ty <- (y - move_max)..(y + move_max),
        tx <- (x - move_max)..(x + move_max),
        tile = {tx, ty},
        tile != from and Board.walkable?(board, open, tile),
        {:ok, way} <- [path(percept, open, from, tile)],
        walk(percept, way).tile == tile,
        do: tile
  end

  defp walk_on([], _percept, run, _tiles_left), do: run
  defp walk_on(_path, _percept, run, 0), do: run

  defp walk_on([tile | rest] = path, percept, run, tiles_left) do
    facing = direction(run.tile, tile)

    cond do
      length(run.steps) == percept.constants.steps_per_turn ->
        run

      Board.closed_door?(percept.board, run.open, tile) ->
        run = put_step(%{run | facing: facing, open: MapSet.put(run.open, tile)}, "open")
        # A plan that can only open it says so by going for its tile all the same.
        if length(run.steps) == percept.constants.steps_per_turn,
          do: %{run | way: [facing | run.way]},
          else: walk_on(path, percept, run, tiles_left)

      true ->
        run = put_step(%{run | tile: tile, facing: facing, path: [tile | run.path], way: [facing | run.way]}, "move")
        walk_on(rest, percept, run, tiles_left - 1)
    end
  end

  # Of two tiles next to each other.
  defp direction({x1, y1}, {x2, y2}), do: {x2 - x1, y2 - y1}

  defp put_step(run, action) do
    %{run | steps: [%{action: action, tile: run.tile, facing: run.facing} | run.steps]}
  end

  defp parse_aim(_percept, _from, nil), do: {:ok, nil}

  defp parse_aim(percept, from, target) do
    with {:ok, tile} <- parse_tile(percept, target) do
      cond do
        tile == from -> {:error, :own_tile}
        not Board.within?(from, tile, percept.gun.range) -> {:error, :out_of_range}
        true -> {:ok, tile}
      end
    end
  end

  defp parse_tile(percept, [x, y]) when is_integer(x) and is_integer(y) do
    if Board.inside?(percept.board, {x, y}), do: {:ok, {x, y}}, else: {:error, :outside_map}
  end

  defp parse_tile(_percept, _), do: {:error, :invalid_draft}

  defp cone(%{self: %{cone: %{} = cone}}, %{goal: nil}, nil) do
    %{target: cone.target, from_step: cone.arming + 1, kept: true, ahead: false}
  end

  defp cone(_percept, _walked, nil), do: nil

  defp cone(percept, walked, aim) do
    %{target: aim, from_step: length(walked.steps) + percept.gun.arm + 1, kept: false, ahead: false}
  end

  # What is left of the turn after the move.
  defp watch(constants, run, cone) do
    Enum.reduce((length(run.steps) + 1)..constants.steps_per_turn//1, run, fn number, run ->
      cond do
        cone == nil -> put_step(run, "idle")
        number < cone.from_step -> run |> face(cone) |> put_step("arm")
        true -> run |> face(cone) |> put_step("armed")
      end
    end)
  end

  defp face(run, cone), do: %{run | facing: Board.direction(run.tile, cone.target)}

  @doc "What the client shows of a compiled draft."
  @spec preview(Percept.t(), run) :: map
  def preview(percept, run) do
    %{constants: constants, board: board, self: self, gun: gun} = percept
    %{move: move, cone: cone} = run
    tiles = if cone, do: Rules.cone_tiles(constants, board, run.open, gun, run.tile, cone.target), else: []

    %{
      start: %{tile: to_list(self.tile), facing: to_list(self.facing)},
      gun: Rules.describe_gun(gun),
      move: move && %{move | path: Enum.map(move.path, &to_list/1)},
      steps:
        for {step, number} <- Enum.with_index(run.steps, 1) do
          %{step: number, action: step.action, tile: to_list(step.tile), facing: to_list(step.facing)}
        end,
      cone:
        cone &&
          %{
            target: to_list(cone.target),
            tiles: Enum.map(tiles, &to_list/1),
            from_step: cone.from_step,
            kept: cone.kept,
            ahead: cone.ahead
          },
      shots: shots(constants, self, gun, cone),
      end: %{
        tile: to_list(run.tile),
        facing: to_list(run.facing),
        sees: constants |> Rules.tiles_in_sight(board, run.open, run) |> Enum.map(&to_list/1),
        chances:
          for {x, y} = tile <- tiles do
            stopped? = Board.pane(board, run.open, run.tile, tile) != nil
            [x, y, if(stopped?, do: 0, else: Rules.hit_chance(constants, board, gun, run.tile, tile, false))]
          end
      }
    }
  end

  # If there is somebody in the cone from the first step in which it can fire.
  defp shots(_constants, _self, _gun, nil), do: 0

  defp shots(constants, self, gun, cone) do
    first = max(cone.from_step, self.reload + 1)
    if first > constants.steps_per_turn, do: 0, else: div(constants.steps_per_turn - first, gun.cycle) + 1
  end

  defp to_list({x, y}), do: [x, y]
end
