defmodule Tactics.Sim.Rules do
  @moduledoc false
  # The constants of a match, and the arithmetic of sight, shots, and cones.

  alias Tactics.Sim.Board

  @positive_keys [:steps_per_turn, :move_max, :health, :patrol_move]
  @number_keys @positive_keys ++
                 [:sight_range, :sight_arc_deg, :cover_penalty_pct, :moving_penalty_pct] ++
                 [:hit_min_pct, :hit_max_pct, :hostile_forget_turns, :hunter_detour_steps] ++
                 [:bot_detour_steps, :bot_hold_range, :bot_retreat_health]
  @gun_keys [:default_gun, :bot_gun, :patrol_gun, :hunter_gun]
  @keys [:guns | @gun_keys] ++ @number_keys

  @sight_arcs [90, 180, 270, 360]
  @widths ["narrow", "medium", "wide"]

  @type gun_id :: String.t()
  @type gun :: %{
          id: gun_id,
          name: String.t(),
          cone: String.t(),
          range: pos_integer,
          arm: pos_integer,
          cycle: pos_integer,
          damage: non_neg_integer,
          near_pct: non_neg_integer,
          near_range: non_neg_integer,
          far_pct: non_neg_integer,
          loud: non_neg_integer
        }
  # Numbers by name, the ids of guns by name, and under `:guns` the guns by id.
  @type constants :: %{atom => non_neg_integer | gun_id | %{gun_id => gun}}
  # Somebody who looks: a character, or anything else with a tile and a facing.
  @type eye :: %{:tile => Board.tile(), :facing => Board.direction(), optional(atom) => term}

  @spec constants(keyword) ::
          {:ok, constants}
          | {:error, {:missing_constants, [atom]} | {:unknown_constants, [atom]} | {:invalid_constant, atom}}
  def constants(keyword) do
    constants = Map.new(keyword)

    case {@keys -- Map.keys(constants), Map.keys(constants) -- @keys} do
      {[], []} ->
        case Enum.find(@keys, &(not valid?(&1, constants))) do
          nil -> {:ok, %{constants | guns: Map.new(constants.guns, &{&1["id"], gun(&1)})}}
          key -> {:error, {:invalid_constant, key}}
        end

      {[], unknown} ->
        {:error, {:unknown_constants, unknown}}

      {missing, _} ->
        {:error, {:missing_constants, missing}}
    end
  end

  defp valid?(:guns, %{guns: guns}) do
    is_list(guns) and guns != [] and Enum.all?(guns, &valid_gun?/1) and guns == Enum.uniq_by(guns, & &1["id"])
  end

  defp valid?(key, constants) when key in @gun_keys, do: Enum.any?(constants.guns, &(&1["id"] == constants[key]))

  defp valid?(key, constants) do
    value = constants[key]

    is_integer(value) and value >= 0 and
      (key not in @positive_keys or value > 0) and
      (key != :sight_arc_deg or value in @sight_arcs)
  end

  # With a range of 2, any direction has a tile to aim at.
  defp valid_gun?(%{"id" => id, "name" => name, "cone" => cone, "range" => range, "arm" => arm, "cycle" => cycle} = gun) do
    is_binary(id) and is_binary(name) and cone in @widths and is_integer(range) and range >= 2 and
      Enum.all?([arm, cycle], &(is_integer(&1) and &1 > 0)) and
      Enum.all?(["damage", "near_pct", "near_range", "far_pct", "loud"], &(is_integer(gun[&1]) and gun[&1] >= 0))
  end

  defp valid_gun?(_), do: false

  @doc "A gun from the way it is written in the constants."
  @spec gun(%{String.t() => term}) :: gun
  def gun(written) do
    %{
      id: written["id"],
      name: written["name"],
      cone: written["cone"],
      range: written["range"],
      arm: written["arm"],
      cycle: written["cycle"],
      damage: written["damage"],
      near_pct: written["near_pct"],
      near_range: written["near_range"],
      far_pct: written["far_pct"],
      loud: written["loud"]
    }
  end

  @doc "What is shown of a gun."
  @spec describe_gun(gun) :: map
  def describe_gun(gun), do: Map.take(gun, [:id, :name, :cone, :range, :arm, :cycle, :damage, :loud])

  @doc """
  The chance to hit in whole percent, for a target within range and in sight.

  The distance is measured in tenths of a tile, rounded down, and what the chance has
  fallen by is rounded down too.
  """
  @spec hit_chance(constants, Board.t(), gun, shooter :: Board.tile(), target :: Board.tile(), moved :: boolean) ::
          0..100
  def hit_chance(constants, board, gun, shooter, target, moved) do
    tenths = integer_sqrt(100 * Board.distance_squared(shooter, target))
    near = 10 * gun.near_range

    by_distance =
      if tenths <= near,
        do: gun.near_pct,
        else: gun.near_pct - div((gun.near_pct - gun.far_pct) * (tenths - near), 10 * gun.range - near)

    cover = if Board.cover?(board, shooter, target), do: constants.cover_penalty_pct, else: 0
    moving = if moved, do: constants.moving_penalty_pct, else: 0

    (by_distance - cover - moving) |> max(constants.hit_min_pct) |> min(constants.hit_max_pct)
  end

  @doc "Whether somebody sees a tile: in the arc, within range, and along a line of sight."
  @spec sees?(constants, Board.t(), Board.open(), eye, Board.tile()) :: boolean
  def sees?(constants, board, open, eye, tile) do
    Board.in_arc?(eye.facing, constants.sight_arc_deg, eye.tile, tile) and
      Board.sees?(board, open, eye.tile, tile, constants.sight_range)
  end

  @doc "Every tile that somebody sees, in rows from the top."
  @spec tiles_in_sight(constants, Board.t(), Board.open(), eye) :: [Board.tile()]
  def tiles_in_sight(constants, board, open, eye) do
    for tile <- Board.around(board, eye.tile, constants.sight_range), sees?(constants, board, open, eye, tile), do: tile
  end

  @doc "Whether the cone of a gun, held at `from` and aimed at `target`, covers a tile."
  @spec in_cone?(constants, Board.t(), Board.open(), gun, from :: Board.tile(), target :: Board.tile(), Board.tile()) ::
          boolean
  def in_cone?(constants, board, open, gun, from, target, tile) do
    in_wedge?(gun.cone, from, target, tile) and Board.within?(from, tile, gun.range) and
      sees?(constants, board, open, aiming(from, target), tile)
  end

  @doc "The tiles of a cone that somebody can stand on."
  @spec cone_tiles(constants, Board.t(), Board.open(), gun, from :: Board.tile(), target :: Board.tile()) ::
          [Board.tile()]
  def cone_tiles(constants, board, open, gun, from, target) do
    eye = aiming(from, target)

    for tile <- Board.around(board, from, gun.range),
        in_wedge?(gun.cone, from, target, tile),
        Board.standable?(board, open, tile),
        sees?(constants, board, open, eye, tile),
        do: tile
  end

  # Whoever aims faces the target.
  defp aiming(from, target), do: %{tile: from, facing: Board.direction(from, target)}

  # Both distances are multiplied by the length of the axis, which cancels out.
  @doc "Whether a tile is between the two edges of a cone, however far away and whatever stands between."
  @spec in_wedge?(width :: String.t(), from :: Board.tile(), target :: Board.tile(), Board.tile()) :: boolean
  def in_wedge?(width, {x, y}, {ax, ay}, {tx, ty}) do
    along = (tx - x) * (ax - x) + (ty - y) * (ay - y)
    sideways = abs((tx - x) * (ay - y) - (ty - y) * (ax - x))

    along > 0 and
      case width do
        "narrow" -> 4 * sideways <= along
        "medium" -> 2 * sideways <= along
        "wide" -> sideways <= along
      end
  end

  defp integer_sqrt(0), do: 0
  defp integer_sqrt(n), do: integer_sqrt(n, n)

  defp integer_sqrt(n, guess) do
    better = div(guess + div(n, guess), 2)
    if better >= guess, do: guess, else: integer_sqrt(n, better)
  end
end
