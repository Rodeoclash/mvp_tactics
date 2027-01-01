defmodule Tactics.Sim.Plan do
  @moduledoc false
  # A plan is plain JSON data and survives a round trip through JSON unchanged:
  #
  #     %{"hold" => boolean, "steps" => [step]}
  #
  # with one entry for every step of a turn. Moves are directions, not tiles, so that a
  # character who was stopped carries on from where it stands.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Rules

  @widths ["narrow", "medium", "wide"]

  @type step :: [String.t() | integer | [integer | [integer]]]
  @type t :: %{String.t() => boolean | [step]}

  defguard is_width(width) when width in @widths

  @doc "The points that a step costs."
  @spec cost(Rules.constants(), step) :: non_neg_integer
  def cost(constants, step) do
    case step do
      ["wait"] -> 0
      ["face", _] -> constants.face_points
      _ -> 1
    end
  end

  @doc "All waits. A cone that is up is held if it can be paid for."
  @spec empty(Rules.constants(), map) :: t
  def empty(constants, character) do
    %{health: health, cone: cone} = character
    hold = health > 0 and cone != nil and Rules.upkeep(constants, cone.width) <= constants.points_per_turn
    %{"hold" => hold, "steps" => List.duplicate(["wait"], constants.steps_per_turn)}
  end

  @doc "The plan as it is played: one that begins with anything but a wait holds no cone, and pays for none."
  @spec settle(t) :: t
  def settle(%{"hold" => true, "steps" => [[action | _] | _]} = plan) when action != "wait", do: %{plan | "hold" => false}
  def settle(plan), do: plan

  @doc "The points that a turn starts with, once a cone that is held is paid for."
  @spec points(Rules.constants(), map, hold :: boolean) ::
          {:ok, non_neg_integer} | {:error, :no_cone | :not_enough_points}
  def points(constants, _character, false), do: {:ok, constants.points_per_turn}
  def points(_constants, %{cone: nil}, true), do: {:error, :no_cone}

  def points(constants, character, true) do
    left = constants.points_per_turn - Rules.upkeep(constants, character.cone.width)
    if left >= 0, do: {:ok, left}, else: {:error, :not_enough_points}
  end

  @doc "Whether a plan keeps the rules of section 2, for a character at the start of a turn."
  @spec check(Rules.constants(), Board.t(), map, t) :: :ok | {:error, atom}
  def check(constants, board, character, %{"hold" => hold, "steps" => steps}) when is_boolean(hold) and is_list(steps) do
    if length(steps) == constants.steps_per_turn do
      with {:ok, points} <- points(constants, character, hold) do
        check_steps(steps, {constants, board}, points, character.bank, nil)
      end
    else
      {:error, :invalid_plan}
    end
  end

  def check(_constants, _board, _character, _plan), do: {:error, :invalid_plan}

  # `setup` is the next step of a cone that has been begun.
  defp check_steps([], _rules, _points, _bank, nil), do: :ok
  defp check_steps([["wait"] | rest], rules, points, bank, nil), do: check_steps(rest, rules, points, bank, nil)

  defp check_steps([["face", tile] = step | rest], {constants, board} = rules, points, bank, nil) do
    left = points - cost(constants, step)

    cond do
      not tile?(board, tile) -> {:error, :invalid_plan}
      left < 0 -> {:error, :not_enough_points}
      true -> check_steps(rest, rules, left, bank, nil)
    end
  end

  defp check_steps([_ | _], _rules, 0, _bank, _setup), do: {:error, :not_enough_points}
  defp check_steps([["sprint", _] | _], _rules, _points, 0, nil), do: {:error, :not_enough_points}

  defp check_steps([["overwatch", tile, width, n] = step | rest], rules, points, bank, setup)
       when is_width(width) and is_integer(n) do
    {constants, board} = rules

    cond do
      step != (setup || ["overwatch", tile, width, 1]) or not tile?(board, tile) -> {:error, :invalid_plan}
      n == Rules.setup(constants, width) -> check_steps(rest, rules, points - 1, bank, nil)
      true -> check_steps(rest, rules, points - 1, bank, ["overwatch", tile, width, n + 1])
    end
  end

  defp check_steps([step | rest], {_, board} = rules, points, bank, nil) do
    bank = if match?(["sprint", _], step), do: bank - 1, else: bank
    if well_formed?(step, board), do: check_steps(rest, rules, points - 1, bank, nil), else: {:error, :invalid_plan}
  end

  defp check_steps(_steps, _rules, _points, _bank, _setup), do: {:error, :invalid_plan}

  defp well_formed?(["move", direction], _board), do: direction?(direction)
  defp well_formed?(["open", direction], _board), do: direction?(direction)
  defp well_formed?(["sprint", [one, other]], _board), do: direction?(one) and direction?(other)
  defp well_formed?(["shot", tile], board), do: tile?(board, tile)
  defp well_formed?(_step, _board), do: false

  defp direction?([dx, dy]), do: dx in -1..1 and dy in -1..1 and [dx, dy] != [0, 0]
  defp direction?(_), do: false

  defp tile?(board, [x, y]) when is_integer(x) and is_integer(y), do: Board.inside?(board, {x, y})
  defp tile?(_board, _), do: false

  @doc "A step of a plan as it is shown: what is done, and to which tile."
  @spec describe(step) :: %{action: String.t(), target: [integer] | nil, width: String.t() | nil}
  def describe(step) do
    case step do
      ["overwatch", target, width, _] -> %{action: "overwatch", target: target, width: width}
      [action, target] when action in ["shot", "face"] -> %{action: action, target: target, width: nil}
      [action | _] -> %{action: action, target: nil, width: nil}
    end
  end
end
