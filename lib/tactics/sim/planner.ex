defmodule Tactics.Sim.Planner do
  @moduledoc false
  # Turns a draft into a plan, and works out what becomes of it if nobody gets in the way.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Rules

  @type step :: %{action: String.t(), tile: Board.tile(), facing: Board.direction()}
  @type run :: %{
          plan: Plan.t(),
          # `path` has the tiles entered, and `steps` counts those for doors too
          move: %{path: [Board.tile()], steps: pos_integer, complete: boolean} | nil,
          # One for every step of the turn, as it is after it
          steps: [step],
          # `from_step` is the first step in which it is armed, from the start of this turn
          cone: %{target: Board.tile(), from_step: pos_integer, kept: boolean} | nil,
          # Where and how the turn ends
          tile: Board.tile(),
          facing: Board.direction(),
          doors: Board.open()
        }

  @doc "`tile_limit` is for whoever wants to walk less far than a move can go."
  @spec compile(Percept.t(), draft :: term, tile_limit :: pos_integer | :infinity) :: {:ok, run} | {:error, atom}
  def compile(percept, draft, tile_limit \\ :infinity) do
    %{constants: constants, self: self, doors: doors} = percept
    start = %{tile: self.tile, facing: self.facing, doors: doors, steps: [], path: [], way: []}

    with {:ok, move, aim} <- parse(draft),
         {:ok, walked, move} <- move(percept, start, move, min(constants.move_max, tile_limit)),
         {:ok, aim} <- aim(percept, walked.tile, aim) do
      cone = cone(percept, walked, move, aim)
      run = watch(constants, walked, cone)

      {:ok,
       %{
         plan: %{"move" => walked.way |> Enum.reverse() |> Enum.map(&to_list/1), "aim" => aim && to_list(aim)},
         move: move,
         steps: Enum.reverse(run.steps),
         cone: cone,
         tile: run.tile,
         facing: run.facing,
         doors: run.doors
       }}
    end
  end

  defp parse(%{"move" => move, "aim" => aim}), do: {:ok, move, aim}
  defp parse(_), do: {:error, :invalid_draft}

  # Where one stands already is no move.
  defp move(_percept, start, nil, _limit), do: {:ok, start, nil}

  defp move(percept, start, target, limit) do
    with {:ok, tile} <- parse_tile(percept, target) do
      cond do
        not Board.walkable?(percept.board, tile) -> {:error, :not_walkable}
        tile == start.tile -> {:ok, start, nil}
        true -> set_out(percept, start, tile, limit)
      end
    end
  end

  defp set_out(percept, start, tile, limit) do
    with {:ok, path} <- path(percept, start.doors, start.tile, tile) do
      run = walk(path, percept, start, limit)
      move = %{path: Enum.reverse(run.path), steps: length(run.steps), complete: run.tile == tile}
      {:ok, run, move}
    end
  end

  @doc """
  The way from one tile to another, round those who are known to stand in it. Somebody who
  stands in the only way may well be gone by then, so that one leads through.
  """
  @spec path(Percept.t(), Board.open(), Board.tile(), Board.tile()) :: {:ok, [Board.tile()]} | {:error, :no_path}
  def path(percept, doors, from, to) do
    with :error <- Pathfinder.path(percept.board, doors, percept.occupied, from, to),
         :error <- Pathfinder.path(percept.board, doors, MapSet.new(), from, to) do
      {:error, :no_path}
    end
  end

  # `way` has a direction for each tile of the path that the character goes for, the latest first.
  defp walk([], _percept, run, _tiles_left), do: run
  defp walk(_path, _percept, run, 0), do: run

  defp walk([tile | rest] = path, percept, run, tiles_left) do
    facing = direction(run.tile, tile)

    cond do
      length(run.steps) == percept.constants.steps_per_turn ->
        run

      Board.closed_door?(percept.board, run.doors, tile) ->
        run = put_step(%{run | facing: facing, doors: MapSet.put(run.doors, tile)}, "open")
        # A plan that can only open it says so by going for its tile all the same.
        if length(run.steps) == percept.constants.steps_per_turn,
          do: %{run | way: [facing | run.way]},
          else: walk(path, percept, run, tiles_left)

      true ->
        run = put_step(%{run | tile: tile, facing: facing, path: [tile | run.path], way: [facing | run.way]}, "move")
        walk(rest, percept, run, tiles_left - 1)
    end
  end

  # Of two tiles next to each other.
  defp direction({x1, y1}, {x2, y2}), do: {x2 - x1, y2 - y1}

  defp put_step(run, action) do
    %{run | steps: [%{action: action, tile: run.tile, facing: run.facing} | run.steps]}
  end

  defp aim(_percept, _from, nil), do: {:ok, nil}

  defp aim(percept, from, target) do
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

  defp cone(%{self: %{cone: %{} = cone}}, _walked, nil, nil) do
    %{target: cone.target, from_step: cone.arming + 1, kept: true}
  end

  defp cone(_percept, _walked, _move, nil), do: nil

  defp cone(percept, walked, _move, aim) do
    %{target: aim, from_step: length(walked.steps) + percept.gun.arm + 1, kept: false}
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
    tiles = if cone, do: Rules.cone_tiles(constants, board, run.doors, gun, run.tile, cone.target), else: []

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
            kept: cone.kept
          },
      shots: shots(constants, self, gun, cone),
      end: %{
        tile: to_list(run.tile),
        facing: to_list(run.facing),
        sees: constants |> Rules.tiles_in_sight(board, run.doors, run) |> Enum.map(&to_list/1),
        chances:
          for {x, y} = tile <- tiles do
            [x, y, Rules.hit_chance(constants, board, gun, run.tile, tile, false)]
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
