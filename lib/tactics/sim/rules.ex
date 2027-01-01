defmodule Tactics.Sim.Rules do
  @moduledoc false
  # The constants of a match, and the arithmetic of sight, shots, and cones.

  alias Tactics.Sim.Board

  @keys ~w(
    steps_per_turn points_per_turn bank_max health shot_damage weapon_range sight_range
    sight_arc_deg face_points
    hit_near_pct hit_near_range hit_far_pct cover_penalty_pct moving_penalty_pct sprint_penalty_pct
    hit_min_pct hit_max_pct cone_narrow_setup cone_medium_setup cone_wide_setup
    cone_narrow_upkeep cone_medium_upkeep cone_wide_upkeep hostile_forget_turns
  )a

  @setup_keys [:cone_narrow_setup, :cone_medium_setup, :cone_wide_setup]
  @positive_keys [:steps_per_turn, :health | @setup_keys]

  @sight_arcs [90, 180, 270, 360]

  @type constants :: %{atom => non_neg_integer}
  # Somebody who looks: a character, or anything else with a tile and a facing.
  @type eye :: %{:tile => Board.tile(), :facing => Board.direction(), optional(atom) => term}
  @type width :: String.t()
  @type cone :: %{target: Board.tile(), width: width}
  @type moved :: :no | :walked | :sprinted

  @spec constants(keyword) ::
          {:ok, constants}
          | {:error, {:missing_constants, [atom]} | {:unknown_constants, [atom]} | {:invalid_constant, atom}}
  def constants(keyword) do
    constants = Map.new(keyword)

    case {@keys -- Map.keys(constants), Map.keys(constants) -- @keys} do
      {[], []} ->
        case Enum.find(@keys, &(not valid?(&1, constants))) do
          nil -> {:ok, constants}
          key -> {:error, {:invalid_constant, key}}
        end

      {[], unknown} ->
        {:error, {:unknown_constants, unknown}}

      {missing, _} ->
        {:error, {:missing_constants, missing}}
    end
  end

  defp valid?(key, constants) do
    value = constants[key]

    is_integer(value) and value >= 0 and
      (key not in @positive_keys or value > 0) and
      (key not in @setup_keys or fits_after_turning?(value, constants)) and
      (key != :sight_arc_deg or value in @sight_arcs)
  end

  # Anybody can turn and then set up any cone within one turn. Hostiles rely on it.
  defp fits_after_turning?(setup, constants) do
    %{steps_per_turn: steps, points_per_turn: points, face_points: face_points} = constants
    setup + 1 <= steps and setup + face_points <= points
  end

  @spec setup(constants, width) :: pos_integer
  def setup(constants, "narrow"), do: constants.cone_narrow_setup
  def setup(constants, "medium"), do: constants.cone_medium_setup
  def setup(constants, "wide"), do: constants.cone_wide_setup

  @spec upkeep(constants, width) :: non_neg_integer
  def upkeep(constants, "narrow"), do: constants.cone_narrow_upkeep
  def upkeep(constants, "medium"), do: constants.cone_medium_upkeep
  def upkeep(constants, "wide"), do: constants.cone_wide_upkeep

  @doc """
  The chance to hit in whole percent, for a target within range and in sight.

  The distance is measured in tenths of a tile, rounded down, and what the chance has
  fallen by is rounded down too.
  """
  @spec hit_chance(constants, Board.t(), shooter :: Board.tile(), target :: Board.tile(), moved) :: 0..100
  def hit_chance(constants, board, shooter, target, moved) do
    tenths = integer_sqrt(100 * Board.distance_squared(shooter, target))
    near = 10 * constants.hit_near_range

    by_distance =
      if tenths <= near do
        constants.hit_near_pct
      else
        fall = constants.hit_near_pct - constants.hit_far_pct
        constants.hit_near_pct - div(fall * (tenths - near), 10 * constants.weapon_range - near)
      end

    cover = if Board.cover?(board, shooter, target), do: constants.cover_penalty_pct, else: 0

    moving =
      case moved do
        :no -> 0
        :walked -> constants.moving_penalty_pct
        :sprinted -> constants.sprint_penalty_pct
      end

    (by_distance - cover - moving) |> max(constants.hit_min_pct) |> min(constants.hit_max_pct)
  end

  @doc "Whether a tile is in the arc that somebody faces."
  @spec faces?(constants, eye, Board.tile()) :: boolean
  def faces?(constants, eye, tile), do: Board.in_arc?(eye.facing, constants.sight_arc_deg, eye.tile, tile)

  @doc "Whether somebody sees a tile: in the arc, within range, and along a line of sight."
  @spec sees?(constants, Board.t(), Board.open(), eye, Board.tile()) :: boolean
  def sees?(constants, board, open, eye, tile) do
    faces?(constants, eye, tile) and Board.sees?(board, open, eye.tile, tile, constants.sight_range)
  end

  @doc "Every tile that somebody sees, in rows from the top."
  @spec tiles_in_sight(constants, Board.t(), Board.open(), eye) :: [Board.tile()]
  def tiles_in_sight(constants, board, open, eye) do
    for tile <- Board.around(board, eye.tile, constants.sight_range), sees?(constants, board, open, eye, tile), do: tile
  end

  @doc "Whether a shot of somebody gets to a tile: within range, and in sight."
  @spec reaches?(constants, Board.t(), Board.open(), eye, Board.tile()) :: boolean
  def reaches?(constants, board, open, eye, tile) do
    Board.within?(eye.tile, tile, constants.weapon_range) and sees?(constants, board, open, eye, tile)
  end

  @doc "Whether a cone of somebody covers a tile."
  @spec in_cone?(constants, Board.t(), Board.open(), eye, cone, Board.tile()) :: boolean
  def in_cone?(constants, board, open, eye, cone, tile) do
    in_wedge?(eye.tile, cone, tile) and reaches?(constants, board, open, eye, tile)
  end

  # Both distances are multiplied by the length of the axis, which cancels out.
  defp in_wedge?({x, y}, cone, {tx, ty}) do
    %{target: {ax, ay}, width: width} = cone
    along = (tx - x) * (ax - x) + (ty - y) * (ay - y)
    sideways = abs((tx - x) * (ay - y) - (ty - y) * (ax - x))

    along > 0 and
      case width do
        "narrow" -> 4 * sideways <= along
        "medium" -> 2 * sideways <= along
        "wide" -> sideways <= along
      end
  end

  @doc "The tiles of a cone that somebody can stand on."
  @spec cone_tiles(constants, Board.t(), Board.open(), eye, cone) :: [Board.tile()]
  def cone_tiles(constants, board, open, eye, cone) do
    for tile <- Board.around(board, eye.tile, constants.weapon_range),
        in_wedge?(eye.tile, cone, tile),
        Board.standable?(board, open, tile),
        sees?(constants, board, open, eye, tile),
        do: tile
  end

  defp integer_sqrt(0), do: 0
  defp integer_sqrt(n), do: integer_sqrt(n, n)

  defp integer_sqrt(n, guess) do
    better = div(guess + div(n, guess), 2)
    if better >= guess, do: guess, else: integer_sqrt(n, better)
  end
end
