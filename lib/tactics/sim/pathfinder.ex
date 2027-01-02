defmodule Tactics.Sim.Pathfinder do
  @moduledoc false

  alias Tactics.Sim.Board

  @type tiles :: MapSet.t(Board.tile())

  @doc """
  The way with the fewest steps, without the tile it starts from. A closed door takes two:
  one to open it, one to go in. Among equals, the one that heads for the target soonest.

  `avoid` are tiles to keep off, except for the target itself.
  """
  @spec path(Board.t(), Board.open(), avoid :: tiles, Board.tile(), Board.tile()) :: {:ok, [Board.tile()]} | :error
  def path(_board, _open, _avoid, tile, tile), do: {:ok, []}

  def path(board, open, avoid, from, to) do
    avoid = avoid |> MapSet.delete(from) |> MapSet.delete(to)
    costs = costs(board, open, avoid, from, to)
    if is_map_key(costs, from), do: {:ok, descend({board, open, &steps/1}, costs, from, to)}, else: :error
  end

  @doc "How many steps it takes to get to a tile, from every tile that is no further away than `from`."
  @spec costs(Board.t(), Board.open(), avoid :: tiles, from :: Board.tile(), to :: Board.tile()) ::
          %{Board.tile() => non_neg_integer}
  def costs(board, open, avoid, from, to), do: flood({board, open, avoid, from}, 0, [to], [], [], %{})

  @doc """
  The way with the fewest steps, where entering a tile that is `exposed?` counts as `extra` steps
  more. So it goes round them for as long as that is worth it.
  """
  @spec hidden_path(
          Board.t(),
          Board.open(),
          avoid :: tiles,
          {exposed? :: (Board.tile() -> boolean), extra :: non_neg_integer},
          Board.tile(),
          Board.tile()
        ) ::
          {:ok, [Board.tile()]} | :error
  def hidden_path(_board, _open, _avoid, _exposed, tile, tile), do: {:ok, []}

  def hidden_path(board, open, avoid, exposure, from, to) do
    avoid = avoid |> MapSet.delete(from) |> MapSet.delete(to)
    costs = hidden_costs(board, open, avoid, exposure, from, to)

    if is_map_key(costs, from),
      do: {:ok, descend({board, open, price(exposure)}, costs, from, to)},
      else: :error
  end

  @doc "Like `costs/5`, with the price of `hidden_path/6`."
  @spec hidden_costs(
          Board.t(),
          Board.open(),
          avoid :: tiles,
          {exposed? :: (Board.tile() -> boolean), extra :: non_neg_integer},
          from :: Board.tile(),
          to :: Board.tile()
        ) :: %{Board.tile() => non_neg_integer}
  def hidden_costs(board, open, avoid, exposure, from, to) do
    spread({board, open, avoid, from}, price(exposure), :gb_sets.singleton({0, to}), %{})
  end

  defp price({exposed?, extra}) do
    fn {_, tile} = entry -> if exposed?.(tile), do: extra + steps(entry), else: steps(entry) end
  end

  @doc """
  The ways to the nearest tiles for which `fits?` holds, by steps, if they have no more than
  `max_tiles` tiles and `max_steps` steps. The way to the tile it starts from is empty.

  `fits?` gets the doors that are open by then, which are those that the way opens too.
  """
  @spec nearest(
          Board.t(),
          Board.open(),
          avoid :: tiles,
          Board.tile(),
          {max_tiles :: non_neg_integer, max_steps :: non_neg_integer},
          fits? :: (Board.open(), Board.tile() -> boolean)
        ) :: [[Board.tile()]]
  def nearest(board, open, avoid, from, limits, fits?) do
    look_around({board, avoid, limits, fits?}, 0, [{from, [], open}], [], MapSet.new())
  end

  # Each place is a tile, the way there with the latest first, and the doors open by then.
  # `now` and `next` are those at `cost` and at one more.
  defp look_around(_search, _cost, [], [], _seen), do: []
  defp look_around({_, _, {_, max_steps}, _}, cost, _now, _next, _seen) when cost > max_steps, do: []

  defp look_around(search, cost, now, next, seen) do
    {board, avoid, {max_tiles, _}, fits?} = search
    now = now |> Enum.uniq_by(&elem(&1, 0)) |> Enum.reject(fn {tile, _, _} -> MapSet.member?(seen, tile) end)

    case Enum.filter(now, fn {tile, _, open} -> fits?.(open, tile) end) do
      [] ->
        seen = Enum.reduce(now, seen, fn {tile, _, _}, seen -> MapSet.put(seen, tile) end)

        reached =
          for {tile, way, open} <- now,
              length(way) < max_tiles,
              direction <- Board.directions(),
              {kind, to} <- [Board.step(board, open, tile, direction)],
              not MapSet.member?(avoid, to),
              do: {kind, {to, [to | way], if(kind == :open, do: MapSet.put(open, to), else: open)}}

        # Opening a door takes a step more.
        sooner = for {:enter, place} <- reached, do: place
        later = for {:open, place} <- reached, do: place
        look_around(search, cost + 1, next ++ sooner, later, seen)

      found ->
        Enum.map(found, fn {_, way, _} -> Enum.reverse(way) end)
    end
  end

  # Of entering a tile, as `Board.step/4` says it.
  defp steps({:enter, _}), do: 1
  defp steps({:open, _}), do: 2

  # Steps from every tile to the target, outwards from the target until `from` is reached.
  # `now`, `next` and `later` are the tiles at `cost`, one more, and two more.
  defp flood(_search, _cost, [], [], [], costs), do: costs
  defp flood({_, _, _, from}, _cost, _now, _next, _later, costs) when is_map_key(costs, from), do: costs
  defp flood(search, cost, [], next, later, costs), do: flood(search, cost + 1, next, later, [], costs)

  defp flood(search, cost, [tile | now], next, later, costs) when is_map_key(costs, tile) do
    flood(search, cost, now, next, later, costs)
  end

  defp flood(search, cost, [tile | now], next, later, costs) do
    {board, open, _avoid, _from} = search
    costs = Map.put(costs, tile, cost)
    neighbours = neighbours(search, tile, costs)

    if Board.closed_door?(board, open, tile),
      do: flood(search, cost, now, next, neighbours ++ later, costs),
      else: flood(search, cost, now, neighbours ++ next, later, costs)
  end

  # The same for prices of any size. It is slower, because it has to keep the tiles in order.
  defp spread({_, _, _, from}, _price, _queue, costs) when is_map_key(costs, from), do: costs

  defp spread(search, price, queue, costs) do
    if :gb_sets.is_empty(queue) do
      costs
    else
      {{cost, tile}, queue} = :gb_sets.take_smallest(queue)
      spread_from(search, price, tile, cost, queue, costs)
    end
  end

  defp spread_from(search, price, tile, _cost, queue, costs) when is_map_key(costs, tile) do
    spread(search, price, queue, costs)
  end

  defp spread_from(search, price, tile, cost, queue, costs) do
    {board, open, _avoid, _from} = search
    costs = Map.put(costs, tile, cost)
    kind = if Board.closed_door?(board, open, tile), do: :open, else: :enter
    cost = cost + price.({kind, tile})
    queue = Enum.reduce(neighbours(search, tile, costs), queue, &:gb_sets.add_element({cost, &1}, &2))
    spread(search, price, queue, costs)
  end

  # The tiles from which one gets onto a tile, and whose cost is not known yet.
  defp neighbours(search, tile, costs) do
    {board, open, avoid, _from} = search
    {x, y} = tile

    for {dx, dy} <- Board.directions(),
        neighbour = {x - dx, y - dy},
        not is_map_key(costs, neighbour),
        Board.walkable?(board, open, neighbour),
        not MapSet.member?(avoid, neighbour),
        Board.step(board, open, neighbour, {dx, dy}) != :blocked,
        do: neighbour
  end

  defp descend(_search, _costs, to, to), do: []

  defp descend({board, open, price} = search, costs, tile, to) do
    cost = Map.fetch!(costs, tile)

    next =
      Board.directions()
      |> Enum.map(&Board.step(board, open, tile, &1))
      |> Enum.filter(&(&1 != :blocked and costs[elem(&1, 1)] == cost - price.(&1)))
      |> Enum.map(&elem(&1, 1))
      |> Enum.min_by(&Board.distance_squared(&1, to))

    [next | descend(search, costs, next, to)]
  end
end
