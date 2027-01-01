defmodule Tactics.Sim.Movement do
  @moduledoc false
  # Everyone who is on a way goes for the next tile of it at once:
  #
  # - who wants a tile that somebody else wants too is stopped;
  # - two who want to swap tiles are stopped;
  # - who wants the tile of somebody who does not get away is stopped.
  #
  # Wanting counts, not getting: who is stopped for another reason still contests a tile.
  # Doors count as they were when the step began, so several can open the same one.

  alias Tactics.Sim.Board

  @type id :: pos_integer
  @type result :: %{
          # The tile entered, or none
          path: [Board.tile()],
          opened: Board.tile() | nil,
          stopped: boolean
        }

  @spec resolve(Board.t(), Board.open(), %{id => Board.tile()}, %{id => Board.direction()}) :: %{id => result}
  def resolve(board, open, tiles, directions) do
    legs = Map.new(directions, fn {id, direction} -> {id, Board.step(board, open, tiles[id], direction)} end)
    entered = advance(tiles, for({id, {:enter, to}} <- legs, into: %{}, do: {id, to}))

    Map.new(legs, fn
      {id, {:open, door}} -> {id, %{path: [], opened: door, stopped: false}}
      {id, _} when is_map_key(entered, id) -> {id, %{path: [entered[id]], opened: nil, stopped: false}}
      {id, _} -> {id, %{path: [], opened: nil, stopped: true}}
    end)
  end

  defp advance(tiles, wants) do
    occupants = Map.new(tiles, fn {id, tile} -> {tile, id} end)
    wanted = wants |> Map.values() |> Enum.frequencies()

    stopped =
      for {id, to} <- wants, wanted[to] > 1 or wants[occupants[to]] == tiles[id], into: MapSet.new(), do: id

    Map.drop(wants, wants |> settle(occupants, stopped) |> MapSet.to_list())
  end

  defp settle(wants, occupants, stopped) do
    blocked =
      for {id, to} <- wants,
          not MapSet.member?(stopped, id),
          occupant = occupants[to],
          not is_map_key(wants, occupant) or MapSet.member?(stopped, occupant),
          do: id

    if blocked == [], do: stopped, else: settle(wants, occupants, MapSet.union(stopped, MapSet.new(blocked)))
  end
end
