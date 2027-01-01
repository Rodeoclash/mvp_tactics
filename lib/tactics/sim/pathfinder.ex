defmodule Tactics.Sim.Pathfinder do
  @moduledoc false

  alias Tactics.Sim.Board

  @doc """
  The way with the fewest steps, without the tile it starts from. A closed door takes two:
  one to open it, one to go in. Among equals, the one that heads for the target soonest.

  `avoid` are tiles to keep off, except for the target itself.
  """
  @spec path(Board.t(), Board.open(), avoid :: MapSet.t(Board.tile()), Board.tile(), Board.tile()) ::
          {:ok, [Board.tile()]} | :error
  def path(_board, _open, _avoid, tile, tile), do: {:ok, []}

  def path(board, open, avoid, from, to) do
    avoid = avoid |> MapSet.delete(from) |> MapSet.delete(to)
    costs = flood({board, open, avoid, from}, 0, [to], [], [], %{})
    if is_map_key(costs, from), do: {:ok, descend(board, open, costs, from, to)}, else: :error
  end

  # Steps from every tile to the target, outwards from the target until `from` is reached.
  # `now`, `next` and `later` are the tiles at `cost`, one more, and two more.
  defp flood(_search, _cost, [], [], [], costs), do: costs
  defp flood({_, _, _, from}, _cost, _now, _next, _later, costs) when is_map_key(costs, from), do: costs
  defp flood(search, cost, [], next, later, costs), do: flood(search, cost + 1, next, later, [], costs)

  defp flood(search, cost, [tile | now], next, later, costs) when is_map_key(costs, tile) do
    flood(search, cost, now, next, later, costs)
  end

  defp flood(search, cost, [tile | now], next, later, costs) do
    {board, open, avoid, _from} = search
    costs = Map.put(costs, tile, cost)
    {x, y} = tile

    neighbours =
      for {dx, dy} <- Board.directions(),
          neighbour = {x - dx, y - dy},
          not is_map_key(costs, neighbour),
          Board.walkable?(board, neighbour),
          not MapSet.member?(avoid, neighbour),
          Board.step(board, open, neighbour, {dx, dy}) != :blocked,
          do: neighbour

    if Board.closed_door?(board, open, tile),
      do: flood(search, cost, now, next, neighbours ++ later, costs),
      else: flood(search, cost, now, neighbours ++ next, later, costs)
  end

  defp descend(_board, _open, _costs, to, to), do: []

  defp descend(board, open, costs, tile, to) do
    cost = Map.fetch!(costs, tile)

    next =
      Board.directions()
      |> Enum.map(&downhill(Board.step(board, open, tile, &1), costs, cost))
      |> Enum.reject(&is_nil/1)
      |> Enum.min_by(&Board.distance_squared(&1, to))

    [next | descend(board, open, costs, next, to)]
  end

  defp downhill({:enter, tile}, costs, cost), do: if(costs[tile] == cost - 1, do: tile)
  defp downhill({:open, tile}, costs, cost), do: if(costs[tile] == cost - 2, do: tile)
  defp downhill(:blocked, _costs, _cost), do: nil
end
