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
  # A place where one can end a move: the way there, the doors open by then, and how many of the
  # tiles entered are ones that somebody would rather not enter
  @type stop :: %{
          tile: Board.tile(),
          way: [Board.tile()],
          open: Board.open(),
          steps: non_neg_integer,
          exposed: non_neg_integer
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
    search = %{traffic: traffic, percept: percept, avoid: avoid, exposed: MapSet.new(), max_steps: traffic.steps}

    case look(search, fits?, 0, [start(percept)], []) do
      {:fit, stops} -> {:fit, Enum.map(stops, & &1.way)}
      {:others, stops} -> {:others, stops |> Enum.uniq_by(& &1.tile) |> Enum.map(&{&1.tile, &1.way})}
    end
  end

  @doc """
  Every place where one can end a move of at most `max_steps` steps and get in nobody's way, the
  nearest first. A tile comes once for each number of steps in which one can get there, by the way
  that enters the fewest of the tiles in `exposed`.
  """
  @spec stops(t, Percept.t(), avoid :: tiles, exposed :: tiles, max_steps :: integer) :: [stop]
        when tiles: MapSet.t(Board.tile())
  def stops(traffic, percept, avoid, exposed, max_steps) do
    search = %{traffic: traffic, percept: percept, avoid: avoid, exposed: exposed, max_steps: max_steps}
    {:others, stops} = look(search, fn _, _ -> false end, 0, [start(percept)], [])
    stops
  end

  defp start(percept), do: {percept.self.tile, [], percept.open, nil, 0}

  # Each place is a tile, the way there with the latest first, what is open by then, the door that
  # it has just opened and has to go through, and how many exposed tiles the way has.
  defp look(search, fits?, step, places, found) do
    %{traffic: traffic, max_steps: max_steps} = search

    stops =
      for {tile, way, open, nil, exposed} <- places,
          can_stay?(traffic, tile, step),
          do: %{tile: tile, way: way, open: open, steps: step, exposed: exposed}

    found = [stops | found]

    case Enum.filter(stops, &fits?.(&1.open, &1.tile)) do
      [] when step >= max_steps or places == [] ->
        {:others, found |> Enum.reverse() |> Enum.concat() |> Enum.map(&forwards/1)}

      [] ->
        next =
          places
          |> Enum.flat_map(&onwards(search, step, &1))
          |> Enum.sort_by(&elem(&1, 4))
          |> Enum.uniq_by(fn {tile, _, _, door, _} -> {tile, door} end)

        look(search, fits?, step + 1, next, found)

      fit ->
        {:fit, Enum.map(fit, &forwards/1)}
    end
  end

  defp forwards(stop), do: %{stop | way: Enum.reverse(stop.way)}

  defp onwards(search, step, {tile, way, open, nil, exposed}) do
    %{traffic: traffic, percept: %{board: board, constants: constants}, avoid: avoid} = search
    now = open_by(traffic, open, step)

    for direction <- Board.directions(),
        length(way) < constants.move_max,
        {kind, to} <- [Board.step(board, now, tile, direction)],
        not MapSet.member?(avoid, to),
        free?(traffic, tile, if(kind == :open, do: tile, else: to), step + 1) do
      if kind == :open,
        do: {tile, way, MapSet.put(open, to), to, exposed},
        else: enter(search, to, way, open, exposed)
    end
  end

  defp onwards(search, step, {tile, way, open, door, exposed}) do
    if free?(search.traffic, tile, door, step + 1), do: [enter(search, door, way, open, exposed)], else: []
  end

  defp enter(search, tile, way, open, exposed) do
    exposed = if MapSet.member?(search.exposed, tile), do: exposed + 1, else: exposed
    {tile, [tile | way], open, nil, exposed}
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
