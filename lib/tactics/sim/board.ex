defmodule Tactics.Sim.Board do
  @moduledoc false
  # The tiles of a map and the geometry on them. Tiles are `{x, y}` tuples inside the
  # rules. Which doors are open is not part of a board: it is passed as `open`, a MapSet
  # of tiles, because every side has its own idea of it.

  @enforce_keys [:width, :height, :rows, :grid, :starts, :posts, :digest]
  defstruct @enforce_keys

  @type tile :: {integer, integer}
  @type direction :: {-1..1, -1..1}
  @type open :: MapSet.t(tile)
  @type post :: %{tile: tile, facing: direction, route: [tile, ...]}
  @type t :: %__MODULE__{
          width: pos_integer,
          height: pos_integer,
          rows: [String.t()],
          grid: tuple,
          starts: %{a: [tile], b: [tile]},
          posts: [post],
          digest: binary
        }

  # Straight ones first, so that equally good ways prefer them.
  @directions [{0, -1}, {1, 0}, {0, 1}, {-1, 0}, {1, -1}, {1, 1}, {-1, 1}, {-1, -1}]

  def directions, do: @directions

  def inside?(board, {x, y}), do: x >= 0 and y >= 0 and x < board.width and y < board.height

  def walkable?(board, tile), do: inside?(board, tile) and at(board, tile) in [:floor, :door]

  def closed_door?(board, open, tile), do: at(board, tile) == :door and not MapSet.member?(open, tile)

  @doc "Whether a character can be on the tile as the doors are now."
  def standable?(board, open, tile) do
    case at(board, tile) do
      :floor -> true
      :door -> MapSet.member?(open, tile)
      _ -> false
    end
  end

  @doc "What walking one tile in a direction does, as far as tiles and doors decide it."
  @spec step(t, open, tile, direction) :: {:enter, tile} | {:open, tile} | :blocked
  def step(board, open, from, direction) do
    {x, y} = from
    {dx, dy} = direction
    to = {x + dx, y + dy}

    cond do
      not walkable?(board, to) -> :blocked
      dx != 0 and dy != 0 and not passes_corner?(board, open, {x + dx, y}, {x, y + dy}) -> :blocked
      closed_door?(board, open, to) -> {:open, to}
      true -> {:enter, to}
    end
  end

  defp passes_corner?(board, open, one, other), do: standable?(board, open, one) or standable?(board, open, other)

  def distance_squared({x1, y1}, {x2, y2}), do: (x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2)

  def within?(from, to, range), do: distance_squared(from, to) <= range * range

  @doc """
  Whether there is a line of sight of at most `range` tiles.

  The line runs between the centres of both tiles, one tile at a time along its longer
  axis. Where it runs exactly between two tiles, either will do. Where it goes on
  diagonally, it is blocked if both tiles at that corner block sight. All of this is the
  same from both ends and in a mirror. What is on the two end tiles does not matter.
  """
  @spec sees?(t, open, tile, tile, range :: non_neg_integer) :: boolean
  def sees?(board, open, from, to, range), do: within?(from, to, range) and clear?(board, open, from, to)

  defp clear?(_board, _open, tile, tile), do: true
  defp clear?(board, open, from, to), do: board |> line(open, from, to) |> follow(1, 0)

  defp line(board, open, {x0, y0}, {x1, y1}) do
    dx = abs(x1 - x0)
    dy = abs(y1 - y0)
    {x0, y0, sign(x1 - x0), sign(y1 - y0), dy > dx, max(dx, dy), min(dx, dy), board, open}
  end

  # `minor` is the offset on the shorter axis of the tile reached at `i - 1`, or
  # `{:both, minor}` if the line can go on from that tile and from `minor - 1` too.
  defp follow({_, _, _, _, _, long, short, _, _} = line, i, minor) when i == long do
    joined?(line, i, minor, short)
  end

  defp follow({_, _, _, _, _, long, short, _, _} = line, i, minor) do
    case line_tiles(long, short, i) do
      # A line never comes to such a place from another one, so `minor` is a number here,
      # and the same as `next - 1`.
      {:both, next} -> fork(line, i, next, goes_on?(line, i, minor, next - 1), goes_on?(line, i, minor, next))
      next -> goes_on?(line, i, minor, next) and follow(line, i + 1, next)
    end
  end

  defp fork(line, i, next, true, true), do: follow(line, i + 1, {:both, next})
  defp fork(line, i, next, true, false), do: follow(line, i + 1, next - 1)
  defp fork(line, i, next, false, true), do: follow(line, i + 1, next)
  defp fork(_line, _i, _next, false, false), do: false

  defp goes_on?(line, i, minor, next), do: not opaque?(line, i, next) and joined?(line, i, minor, next)

  defp line_tiles(long, short, i) do
    doubled = 2 * i * short + long
    nearest = div(doubled, 2 * long)
    if rem(doubled, 2 * long) == 0, do: {:both, nearest}, else: nearest
  end

  defp joined?(_line, _i, {:both, minor}, minor), do: true
  defp joined?(_line, _i, minor, minor), do: true
  defp joined?(line, i, minor, next), do: not (opaque?(line, i, minor) and opaque?(line, i - 1, next))

  defp opaque?({_, _, _, _, _, _, _, board, open} = line, i, minor) do
    tile = on_line(line, i, minor)

    case at(board, tile) do
      :wall -> true
      :door -> not MapSet.member?(open, tile)
      _ -> false
    end
  end

  defp on_line({x, y, sx, sy, true, _, _, _, _}, i, minor), do: {x + sx * minor, y + sy * i}
  defp on_line({x, y, sx, sy, false, _, _, _, _}, i, minor), do: {x + sx * i, y + sy * minor}

  @doc """
  Whether a target is behind low cover from a shooter: the tile of the line next to the
  target is low cover. Where the line runs exactly between two tiles, either counts.
  """
  @spec cover?(t, shooter :: tile, target :: tile) :: boolean
  def cover?(board, shooter, target) do
    {_, _, _, _, _, long, short, _, _} = line = line(board, nil, shooter, target)

    if long < 2 do
      false
    else
      case line_tiles(long, short, long - 1) do
        {:both, minor} -> low?(line, long - 1, minor) or low?(line, long - 1, minor - 1)
        minor -> low?(line, long - 1, minor)
      end
    end
  end

  defp low?({_, _, _, _, _, _, _, board, _} = line, i, minor), do: at(board, on_line(line, i, minor)) == :low

  @doc "Every tile within `range`, in rows from the top."
  @spec around(t, tile, range :: non_neg_integer) :: [tile]
  def around(board, tile, range) do
    {x, y} = tile

    for ty <- max(y - range, 0)..min(y + range, board.height - 1)//1,
        tx <- max(x - range, 0)..min(x + range, board.width - 1)//1,
        within?(tile, {tx, ty}, range),
        do: {tx, ty}
  end

  def at(board, {x, y}), do: elem(board.grid, y * board.width + x)

  defp sign(0), do: 0
  defp sign(n) when n > 0, do: 1
  defp sign(_), do: -1
end
