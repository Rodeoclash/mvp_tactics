defmodule Tactics.Sim.Plan do
  @moduledoc false
  # A plan is plain JSON data and survives a round trip through JSON unchanged:
  #
  #     %{"move" => [[dx, dy]], "aim" => [x, y] | nil}
  #
  # A move is the directions of its way, one for each tile, so a closed door on it is one entry
  # although it takes two steps. An empty list is no move.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Rules

  @type t :: %{String.t() => [[integer]] | [integer] | nil}

  @doc "No move and no aim, which keeps a cone that is up."
  @spec empty() :: t
  def empty, do: %{"move" => [], "aim" => nil}

  @doc """
  Whether a plan can be played. How far the target of an aim is depends on where the character
  gets to, so that is up to whoever makes the plan.
  """
  @spec valid?(Rules.constants(), Board.t(), t) :: boolean
  def valid?(constants, board, %{"move" => move, "aim" => aim}) when is_list(move) do
    length(move) <= constants.move_max and Enum.all?(move, &direction?/1) and (aim == nil or tile?(board, aim))
  end

  def valid?(_constants, _board, _plan), do: false

  defp direction?([dx, dy]), do: dx in -1..1 and dy in -1..1 and [dx, dy] != [0, 0]
  defp direction?(_), do: false

  defp tile?(board, [x, y]) when is_integer(x) and is_integer(y), do: Board.inside?(board, {x, y})
  defp tile?(_board, _), do: false
end
