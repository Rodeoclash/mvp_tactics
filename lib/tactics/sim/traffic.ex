defmodule Tactics.Sim.Traffic do
  @moduledoc false
  # Ways that do not get in the way of what others of a squad have planned. Two who want the same
  # tile in the same step stop each other, so a bot has to know where its squad is in every step,
  # and not only where it ends up.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Planner

  @type t :: %{
          # Of each of them, where it is as the turn begins and after every step
          tiles: [tuple],
          # The doors that they open, by step
          opened: [{step :: pos_integer, Board.tile()}],
          steps: pos_integer
        }

  @spec new([%{tile: Board.tile(), run: Planner.run()}], steps :: pos_integer) :: t
  def new(mates, steps) do
    %{
      tiles: for(mate <- mates, do: List.to_tuple([mate.tile | Enum.map(mate.run.steps, & &1.tile)])),
      opened:
        for(
          mate <- mates,
          {%{action: "open", tile: {x, y}, facing: {dx, dy}}, step} <- Enum.with_index(mate.run.steps, 1),
          do: {step, {x + dx, y + dy}}
        ),
      steps: steps
    }
  end

  @doc "Whether somebody who walks a way, and then stays, gets in nobody's way."
  @spec clear?(t, Percept.t(), [Board.tile()]) :: boolean
  def clear?(traffic, percept, way) do
    way = Enum.take(way, percept.constants.move_max)
    clear?(traffic, percept.board, percept.open, percept.self.tile, way, 0)
  end

  defp clear?(traffic, _board, _open, tile, [], step), do: can_stay?(traffic, tile, step)
  defp clear?(%{steps: steps}, _board, _open, _tile, _way, steps), do: true

  defp clear?(traffic, board, open, tile, [next | rest] = way, step) do
    if Board.closed_door?(board, open_by(traffic, open, step), next),
      do: free?(traffic, tile, tile, step + 1) and clear?(traffic, board, MapSet.put(open, next), tile, way, step + 1),
      else: free?(traffic, tile, next, step + 1) and clear?(traffic, board, open, next, rest, step + 1)
  end

  @doc """
  The ways to the nearest tiles for which `fits?` holds, by steps, among all that can be walked in
  a turn and get in nobody's way. `fits?` gets the doors and panes that are open by then.

  If there are none, every tile that one can walk to and stay on, with the way there, and the
  nearest first. The way to the tile it starts from is empty.

  `avoid` are tiles to keep off in every step.
  """
  @spec ways(t, Percept.t(), avoid :: MapSet.t(Board.tile()), fits? :: (Board.open(), Board.tile() -> boolean)) ::
          {:fit, [[Board.tile()]]} | {:others, [{Board.tile(), [Board.tile()]}]}
  def ways(traffic, percept, avoid, fits?) do
    look(
      {traffic, percept.board, avoid, percept.constants.move_max, fits?},
      0,
      [{percept.self.tile, [], percept.open, nil}],
      []
    )
  end

  # Each place is a tile, the way there with the latest first, what is open by then, and the door
  # that it has just opened and has to go through.
  defp look({traffic, _, _, _, fits?} = search, step, places, found) do
    stops = for {tile, way, open, nil} <- places, can_stay?(traffic, tile, step), do: {tile, way, open}

    case Enum.filter(stops, fn {tile, _, open} -> fits?.(open, tile) end) do
      [] ->
        found = Enum.reduce(stops, found, fn {tile, way, _}, found -> [{tile, way} | found] end)

        if step == traffic.steps or places == [] do
          {:others,
           for({tile, way} <- found |> Enum.reverse() |> Enum.uniq_by(&elem(&1, 0)), do: {tile, Enum.reverse(way)})}
        else
          next = Enum.flat_map(places, &onwards(search, step, &1))
          look(search, step + 1, Enum.uniq_by(next, fn {tile, _, _, door} -> {tile, door} end), found)
        end

      fit ->
        {:fit, Enum.map(fit, fn {_, way, _} -> Enum.reverse(way) end)}
    end
  end

  defp onwards({traffic, _, _, _, _}, step, {tile, way, open, door}) when door != nil do
    if free?(traffic, tile, door, step + 1), do: [{door, [door | way], open, nil}], else: []
  end

  defp onwards({_, _, _, max_tiles, _}, _step, {_, way, _, nil}) when length(way) == max_tiles, do: []

  defp onwards({traffic, board, avoid, _, _}, step, {tile, way, open, nil}) do
    now = open_by(traffic, open, step)

    for direction <- Board.directions(),
        {kind, to} <- [Board.step(board, now, tile, direction)],
        not MapSet.member?(avoid, to),
        free?(traffic, tile, if(kind == :open, do: tile, else: to), step + 1) do
      if kind == :open, do: {tile, way, MapSet.put(open, to), to}, else: {to, [to | way], open, nil}
    end
  end

  # Doors count as they are when a step begins.
  defp open_by(%{opened: []}, open, _step), do: open
  defp open_by(%{opened: opened}, open, step), do: for({at, door} <- opened, at <= step, into: open, do: door)

  # Whether nobody wants the tile in that step, or stays on it, or comes the other way.
  defp free?(%{tiles: tiles}, from, to, step) do
    not Enum.any?(tiles, fn mate ->
      there = elem(mate, step)
      there == to or (there == from and elem(mate, step - 1) == to)
    end)
  end

  defp can_stay?(%{steps: steps} = traffic, tile, step) do
    Enum.all?((step + 1)..steps//1, &free?(traffic, tile, tile, &1))
  end
end
