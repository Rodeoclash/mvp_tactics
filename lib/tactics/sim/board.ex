defmodule Tactics.Sim.Board do
  @moduledoc false
  # The tiles of a map and the geometry on them. Tiles are `{x, y}` tuples inside the
  # rules. Which doors are open and which panes are broken is not part of a board: it is
  # passed as `open`, a MapSet of tiles, because every side has its own idea of it.

  @enforce_keys [:name, :width, :height, :layout, :grid, :doors, :panes, :starts, :posts, :digest]
  defstruct @enforce_keys

  @type tile :: {integer, integer}
  @type direction :: {-1..1, -1..1}
  @type open :: MapSet.t(tile)
  # What the terrain and the object on a tile come to. One that `opens` is a door: closed, it
  # has to be opened to walk on, and once open it ends no line of sight. One that `breaks` is a
  # pane of glass: whole, it stops every shot, and once broken it can be walked on.
  @type properties :: %{walk: boolean, see: boolean, cover: boolean, opens: boolean, breaks: boolean}
  @type start :: %{tile: tile, facing: direction}
  @type post :: %{tile: tile, facing: direction, route: [tile, ...]}
  @type t :: %__MODULE__{
          name: String.t(),
          width: pos_integer,
          height: pos_integer,
          # The map as it is shown
          layout: map,
          # The properties of every tile, row by row
          grid: tuple,
          # In rows from the top, and so are the panes
          doors: [tile],
          panes: [tile],
          # By squad. The squads that there can be are those that have starts
          starts: %{atom => [start]},
          posts: [post],
          digest: binary
        }

  # Straight ones first, so that equally good ways prefer them.
  @directions [{0, -1}, {1, 0}, {0, 1}, {-1, 0}, {1, -1}, {1, 1}, {-1, 1}, {-1, -1}]

  def directions, do: @directions

  @doc "The map as everybody knows it, without what says where characters start and hostiles go."
  @spec without_places(t) :: t
  def without_places(board), do: %{board | starts: %{}, posts: [], digest: ""}

  def inside?(board, {x, y}), do: x >= 0 and y >= 0 and x < board.width and y < board.height

  @doc "Whether one can get onto the tile, through a door that is still closed too."
  @spec walkable?(t, open, tile) :: boolean
  def walkable?(board, open, tile), do: inside?(board, tile) and passable?(at(board, tile), open, tile)

  defp passable?(%{walk: walk, breaks: breaks}, open, tile), do: walk or (breaks and MapSet.member?(open, tile))

  def closed_door?(board, open, tile), do: at(board, tile).opens and not MapSet.member?(open, tile)

  @doc "Whether a character can be on the tile as the doors and the panes are now."
  def standable?(board, open, tile), do: walkable?(board, open, tile) and not closed_door?(board, open, tile)

  @doc "What walking one tile in a direction does, as far as tiles and doors decide it."
  @spec step(t, open, tile, direction) :: {:enter, tile} | {:open, tile} | :blocked
  def step(board, open, from, direction) do
    {x, y} = from
    {dx, dy} = direction
    to = {x + dx, y + dy}

    cond do
      not walkable?(board, open, to) -> :blocked
      dx != 0 and dy != 0 and not passes_corner?(board, open, {x + dx, y}, {x, y + dy}) -> :blocked
      closed_door?(board, open, to) -> {:open, to}
      true -> {:enter, to}
    end
  end

  defp passes_corner?(board, open, one, other), do: standable?(board, open, one) or standable?(board, open, other)

  def distance_squared({x1, y1}, {x2, y2}), do: (x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2)

  def within?(from, to, range), do: distance_squared(from, to) <= range * range

  @doc "The last tile of the map in a direction that is within `range`, or nil at the edge."
  @spec ahead(t, tile, direction, range :: pos_integer) :: tile | nil
  def ahead(board, from, direction, range) do
    {x, y} = from
    {dx, dy} = direction

    range..1//-1
    |> Enum.map(&{x + dx * &1, y + dy * &1})
    |> Enum.find(&(inside?(board, &1) and within?(from, &1, range)))
  end

  @doc "The direction nearest to the way from one tile to another, or nil if they are the same."
  @spec direction(tile, tile) :: direction | nil
  def direction(tile, tile), do: nil

  def direction({x1, y1}, {x2, y2}) do
    {dx, dy} = {x2 - x1, y2 - y1}
    long = max(abs(dx), abs(dy))
    short = min(abs(dx), abs(dy))

    cond do
      # More than 22.5 degrees off the straight direction. The tangent of that is the root of 2, less 1.
      2 * short * short > (long - short) * (long - short) -> {sign(dx), sign(dy)}
      abs(dx) == long -> {sign(dx), 0}
      true -> {0, sign(dy)}
    end
  end

  @doc """
  Whether a tile is in the arc of 90, 180, 270, or 360 degrees around a direction. Its
  edges belong to it, and so does the tile that one looks from.
  """
  @spec in_arc?(direction, arc :: pos_integer, from :: tile, tile) :: boolean
  def in_arc?({fx, fy}, arc, {x, y}, {tx, ty}) do
    ahead = (tx - x) * fx + (ty - y) * fy
    aside = abs((tx - x) * fy - (ty - y) * fx)

    case arc do
      90 -> ahead >= aside
      180 -> ahead >= 0
      270 -> ahead >= -aside
      360 -> true
    end
  end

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
  defp clear?(board, open, from, to), do: board |> line(open, from, to, false) |> follow(1, 0) == :clear

  @doc """
  The first whole pane that stops a shot along a line of sight, or nil if it goes through. Panes
  stop a shot by the same geometry as walls end a line of sight.
  """
  @spec pane(t, open, shooter :: tile, target :: tile) :: tile | nil
  def pane(%{panes: []}, _open, _from, _to), do: nil
  def pane(_board, _open, tile, tile), do: nil

  def pane(board, open, from, to) do
    line = line(board, open, from, to, true)

    case follow(line, 1, 0) do
      :clear -> nil
      i -> line |> stoppers(i) |> Enum.find(&whole_pane?(board, open, &1))
    end
  end

  defp whole_pane?(board, open, tile) do
    inside?(board, tile) and at(board, tile).breaks and not MapSet.member?(open, tile)
  end

  # What can have stopped a line at `i`: the tile there, and then those at the corner before it.
  defp stoppers({_, _, _, _, _, long, short, _, _, _} = line, i) do
    now = minors(long, short, i)
    before = minors(long, short, i - 1)

    Enum.map(now, &on_line(line, i, &1)) ++
      Enum.map(before, &on_line(line, i, &1)) ++ Enum.map(now, &on_line(line, i - 1, &1))
  end

  defp minors(long, short, i) do
    case line_tiles(long, short, i) do
      {:both, minor} -> [minor, minor - 1]
      minor -> [minor]
    end
  end

  # With `panes?`, a whole pane stops the line too.
  defp line(board, open, {x0, y0}, {x1, y1}, panes?) do
    dx = abs(x1 - x0)
    dy = abs(y1 - y0)
    {x0, y0, sign(x1 - x0), sign(y1 - y0), dy > dx, max(dx, dy), min(dx, dy), board, open, panes?}
  end

  # Whether the line gets to its end, or else where along the longer axis it is stopped.
  # `minor` is the offset on the shorter axis of the tile reached at `i - 1`, or
  # `{:both, minor}` if the line can go on from that tile and from `minor - 1` too.
  defp follow({_, _, _, _, _, long, short, _, _, _} = line, i, minor) when i == long do
    if joined?(line, i, minor, short), do: :clear, else: i
  end

  defp follow({_, _, _, _, _, long, short, _, _, _} = line, i, minor) do
    case line_tiles(long, short, i) do
      # A line never comes to such a place from another one, so `minor` is a number here,
      # and the same as `next - 1`.
      {:both, next} -> fork(line, i, next, goes_on?(line, i, minor, next - 1), goes_on?(line, i, minor, next))
      next -> if goes_on?(line, i, minor, next), do: follow(line, i + 1, next), else: i
    end
  end

  defp fork(line, i, next, true, true), do: follow(line, i + 1, {:both, next})
  defp fork(line, i, next, true, false), do: follow(line, i + 1, next - 1)
  defp fork(line, i, next, false, true), do: follow(line, i + 1, next)
  defp fork(_line, i, _next, false, false), do: i

  defp goes_on?(line, i, minor, next), do: not stops?(line, i, next) and joined?(line, i, minor, next)

  defp line_tiles(long, short, i) do
    doubled = 2 * i * short + long
    nearest = div(doubled, 2 * long)
    if rem(doubled, 2 * long) == 0, do: {:both, nearest}, else: nearest
  end

  defp joined?(_line, _i, {:both, minor}, minor), do: true
  defp joined?(_line, _i, minor, minor), do: true
  defp joined?(line, i, minor, next), do: not (stops?(line, i, minor) and stops?(line, i - 1, next))

  defp stops?({_, _, _, _, _, _, _, board, open, panes?} = line, i, minor) do
    tile = on_line(line, i, minor)

    case at(board, tile) do
      %{see: false, opens: opens} -> not (opens and MapSet.member?(open, tile))
      %{breaks: true} when panes? -> not MapSet.member?(open, tile)
      _ -> false
    end
  end

  defp on_line({x, y, sx, sy, true, _, _, _, _, _}, i, minor), do: {x + sx * minor, y + sy * i}
  defp on_line({x, y, sx, sy, false, _, _, _, _, _}, i, minor), do: {x + sx * i, y + sy * minor}

  @doc """
  Whether a target is behind low cover from a shooter: the tile of the line next to the
  target is low cover. Where the line runs exactly between two tiles, either counts.
  """
  @spec cover?(t, shooter :: tile, target :: tile) :: boolean
  def cover?(board, shooter, target) do
    {_, _, _, _, _, long, short, _, _, _} = line = line(board, nil, shooter, target, false)

    if long < 2 do
      false
    else
      case line_tiles(long, short, long - 1) do
        {:both, minor} -> low?(line, long - 1, minor) or low?(line, long - 1, minor - 1)
        minor -> low?(line, long - 1, minor)
      end
    end
  end

  defp low?({_, _, _, _, _, _, _, board, _, _} = line, i, minor), do: at(board, on_line(line, i, minor)).cover

  @doc "Every tile within `range`, in rows from the top."
  @spec around(t, tile, range :: non_neg_integer) :: [tile]
  def around(board, tile, range) do
    {x, y} = tile

    for ty <- max(y - range, 0)..min(y + range, board.height - 1)//1,
        tx <- max(x - range, 0)..min(x + range, board.width - 1)//1,
        within?(tile, {tx, ty}, range),
        do: {tx, ty}
  end

  defp at(board, {x, y}), do: elem(board.grid, y * board.width + x)

  defp sign(0), do: 0
  defp sign(n) when n > 0, do: 1
  defp sign(_), do: -1
end
