defmodule Tactics.Sim.Conduct do
  @moduledoc false
  # What hostiles and bots can do with a turn, all of it one move and then one aim, as anybody
  # else's. They keep a cone that does what they want, because another would have to arm.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Percept
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Rules

  # As the map is drawn, from the top.
  @clockwise [{0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}]

  @doc "Stays, with the cone that is up."
  @spec keep(Percept.t()) :: Planner.run()
  def keep(percept), do: Planner.finish(percept, Planner.walk(percept, []), nil)

  @doc "Stays and aims at a tile in range."
  @spec aim(Percept.t(), Board.tile()) :: Planner.run()
  def aim(%{self: %{cone: %{target: target}}} = percept, target), do: keep(percept)
  def aim(percept, target), do: Planner.finish(percept, Planner.walk(percept, []), target)

  @doc "Stays and aims at a tile however far it is, unless its cone covers it already."
  @spec watch(Percept.t(), Board.tile()) :: Planner.run()
  def watch(percept, target) do
    %{self: self, gun: gun} = percept

    cond do
      # It walked onto the tile since. There is no way to point at it.
      target == self.tile -> aim(percept, beside(percept, self.facing, 0))
      covers?(percept, target) -> keep(percept)
      true -> aim(percept, towards(self.tile, target, gun.range))
    end
  end

  @doc "Whether the cone that is up covers a tile."
  @spec covers?(Percept.t(), Board.tile()) :: boolean
  def covers?(%{self: %{cone: nil}}, _tile), do: false

  def covers?(percept, tile) do
    %{self: self, constants: constants, board: board, open: open, gun: gun} = percept
    Rules.in_cone?(constants, board, open, gun, self.tile, self.cone.target, tile)
  end

  @doc "Whether a tile can be seen from another one, which is the same both ways."
  @spec in_view?(Percept.t(), from :: Board.tile(), Board.open(), Board.tile()) :: boolean
  def in_view?(percept, from, open, tile) do
    Board.sees?(percept.board, open, from, tile, percept.constants.sight_range)
  end

  @doc """
  What to aim at from a tile that is out of view of the target: where somebody who comes from
  there leaves its view. That is the corner, seen from the other side. If the way goes round
  more than one, it is the last tile of it, and without a way the direction has to do.
  """
  @spec corner(Percept.t(), Board.open(), from :: Board.tile(), target :: Board.tile()) :: Board.tile()
  def corner(percept, open, tile, target) do
    corner =
      case Planner.path(percept, open, tile, target) do
        {:ok, [next | _] = path} ->
          corner = Enum.find(path, &in_view?(percept, target, open, &1))
          if in_view?(percept, tile, open, corner), do: corner, else: next

        {:error, :no_path} ->
          target
      end

    towards(tile, corner, percept.gun.range)
  end

  @doc "Walks a path, at most `tile_limit` tiles of it, and aims at what `target` gives for where that ends."
  @spec go(Percept.t(), [Board.tile()], tile_limit :: pos_integer | :infinity, (Planner.walked() -> Board.tile() | nil)) ::
          Planner.run()
  def go(percept, path, tile_limit \\ :infinity, target) do
    walked = Planner.walk(percept, path, tile_limit)
    Planner.finish(percept, walked, target.(walked))
  end

  @doc """
  Runs along a path to a tile and aims there. It stops a tile short, so that it has something
  to aim at, and stands if it is no further away than that.
  """
  @spec approach(Percept.t(), {:ok, [Board.tile()]} | {:error, :no_path}, Board.tile()) :: Planner.run()
  def approach(percept, {:ok, [_, _ | _] = path}, target) do
    go(percept, Enum.drop(path, -1), &towards(&1.tile, target, percept.gun.range))
  end

  def approach(percept, {:ok, _}, target), do: watch(percept, target)
  def approach(percept, {:error, :no_path}, target), do: watch(percept, target)

  @doc """
  The tile next to a character that is so many eighths of a turn on from a direction. At the
  edge of a map there may be none, and then it is the one nearest to that.
  """
  @spec beside(Percept.t(), Board.direction(), eighths :: non_neg_integer) :: Board.tile()
  def beside(percept, direction, eighths) do
    %{self: self, board: board} = percept
    ahead = Enum.find_index(@clockwise, &(&1 == direction)) + eighths

    [0, 1, -1, 2, -2, 3, -3]
    |> Enum.map(&in_front(%{self | facing: Enum.at(@clockwise, Integer.mod(ahead + &1, 8))}))
    |> Enum.find(&Board.inside?(board, &1))
  end

  @doc "The tile in front of a post or a character."
  @spec in_front(Rules.eye()) :: Board.tile()
  def in_front(eye) do
    %{tile: {x, y}, facing: {dx, dy}} = eye
    {x + dx, y + dy}
  end

  @doc "The target if it is in range, or the last tile on the line to it that is."
  @spec towards(Board.tile(), target :: Board.tile(), range :: pos_integer) :: Board.tile()
  def towards({x, y} = from, {tx, ty}, range) do
    {dx, dy} = {tx - x, ty - y}
    long = max(abs(dx), abs(dy))
    on_line = fn distance, i -> Integer.floor_div(2 * distance * i + long, 2 * long) end

    long..1//-1
    |> Enum.map(&{x + on_line.(dx, &1), y + on_line.(dy, &1)})
    |> Enum.find(&Board.within?(from, &1, range))
  end
end
