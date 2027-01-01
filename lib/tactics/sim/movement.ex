defmodule Tactics.Sim.Movement do
  @moduledoc false
  # Everyone moves at once. A step has two halves: in the first everybody who moves takes
  # one tile, in the second those who sprint take another. In each half:
  #
  # - who wants a tile that somebody else wants too is stopped. So is who wants to end the
  #   step on the tile on which somebody else wants to end it, in whichever half;
  # - two who want to swap tiles are stopped;
  # - who wants the tile of somebody who does not get away is stopped.
  #
  # Wanting counts, not getting: who is stopped for another reason still contests a tile.
  # Doors count as they were when the step began.

  alias Tactics.Sim.Board

  @type id :: pos_integer
  @type intent :: {:walk, [Board.direction()]} | {:open, Board.direction()}
  @type result :: %{
          path: [Board.tile()],
          opened: Board.tile() | nil,
          stopped: boolean,
          # The way it went last, or nil if it did not get anywhere
          facing: Board.direction() | nil
        }

  @spec resolve(Board.t(), Board.open(), %{id => Board.tile()}, %{id => intent}) :: %{id => result}
  def resolve(board, open, tiles, intents) do
    legs = Map.new(intents, fn {id, intent} -> {id, legs(board, open, tiles[id], intent)} end)

    first = for {id, [{:enter, to} | _]} <- legs, into: %{}, do: {id, to}
    ends = Map.new(first, fn {id, to} -> {id, last_tile(legs[id], to)} end)
    contested_ends = contested(ends)
    contested = contested(first)

    moved_first =
      advance(tiles, first, fn id, to ->
        MapSet.member?(contested, to) or (ends[id] == to and MapSet.member?(contested_ends, to))
      end)

    halfway = Map.merge(tiles, moved_first)
    second = for {id, [_, {:enter, to}]} <- legs, is_map_key(moved_first, id), into: %{}, do: {id, to}
    moved_second = advance(halfway, second, fn _id, to -> MapSet.member?(contested_ends, to) end)

    Map.new(intents, fn {id, intent} ->
      path = Enum.reject([moved_first[id], moved_second[id]], &is_nil/1)
      opened = opened(legs[id], path)
      stopped = stopped?(intent, legs[id], path)
      {id, %{path: path, opened: opened, stopped: stopped, facing: facing(intent, opened, path, stopped)}}
    end)
  end

  defp legs(board, open, tile, {:open, direction}) do
    case Board.step(board, open, tile, direction) do
      {:open, door} -> [{:open, door}]
      # Somebody was faster: there is nothing to open, and the plan goes on as it was.
      {:enter, _} -> [:already_open]
      :blocked -> [:blocked]
    end
  end

  defp legs(board, open, tile, {:walk, [direction | rest]}) do
    case {Board.step(board, open, tile, direction), rest} do
      {{:enter, to}, [second]} -> [{:enter, to}, Board.step(board, open, to, second)]
      {leg, _} -> [leg]
    end
  end

  defp last_tile([_, {:enter, to}], _first), do: to
  defp last_tile(_legs, first), do: first

  defp contested(wants) do
    for {tile, count} <- wants |> Map.values() |> Enum.frequencies(), count > 1, into: MapSet.new(), do: tile
  end

  defp advance(tiles, wants, contested?) do
    occupants = Map.new(tiles, fn {id, tile} -> {tile, id} end)

    stopped =
      for {id, to} <- wants,
          contested?.(id, to) or wants[occupants[to]] == tiles[id],
          into: MapSet.new(),
          do: id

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

  defp opened([{:open, door}], _path), do: door
  defp opened([_, {:open, door}], [_]), do: door
  defp opened(_legs, _path), do: nil

  # Who opens a door turns to it, also if somebody else was faster.
  defp facing({:open, direction}, _opened, _path, stopped), do: if(not stopped, do: direction)

  defp facing({:walk, directions}, opened, path, _stopped) do
    case length(path) + if(opened, do: 1, else: 0) do
      0 -> nil
      worked -> Enum.at(directions, worked - 1)
    end
  end

  defp stopped?({:open, _}, legs, _path), do: legs == [:blocked]
  defp stopped?({:walk, directions}, _legs, path), do: length(path) < length(directions)
end
