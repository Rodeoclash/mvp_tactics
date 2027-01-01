defmodule Tactics.SimHelpers do
  @moduledoc false
  # Small matches drawn in text. Digits are characters on floor, by number:
  #
  #     start(["1..2"], %{1 => :a, 2 => :b})
  #
  # A hostile is its archetype, or `{archetype, facing: [1, 0], route: [[x, y], ...]}`.
  #
  # Everybody sees all round, unless the constants say otherwise, so that only the tests
  # about facing have to think of it. The constants of `constants/1` are the live ones.

  alias Tactics.Sim
  alias Tactics.Sim.Board

  @yard01 "priv/maps/yard01.json"
  @types "priv/types.json"

  # No chance involved: every shot hits.
  @certain [hit_near_pct: 100, hit_far_pct: 100, hit_max_pct: 100, cover_penalty_pct: 0] ++
             [moving_penalty_pct: 0, sprint_penalty_pct: 0]

  def constants(overrides \\ []) do
    :tactics |> Application.fetch_env!(Sim) |> Keyword.fetch!(:constants) |> Keyword.merge(overrides)
  end

  def certain(overrides \\ []), do: Keyword.merge(@certain, overrides)

  def yard01 do
    {:ok, map} = Sim.load_map(File.read!(@yard01), File.read!(@types))
    map
  end

  @doc "Options are `:constants`, `:seed`, and `:facing` of the players by id, which is east if not given."
  def start(rows, people, opts \\ []) do
    places = places(rows)
    ids = Enum.sort(Map.keys(people))
    facing = opts[:facing] || %{}

    starts = fn side ->
      for id <- ids, people[id] == side, do: %{"tile" => places[id], "facing" => facing[id] || [1, 0]}
    end

    posts = for id <- ids, people[id] not in [:a, :b], do: post(people[id], places[id])

    map = arena(rows, %{"a" => starts.(:a), "b" => starts.(:b)}, posts)

    roster = Enum.map(ids, &roster_entry(&1, people[&1]))
    constants = constants(Keyword.merge([sight_arc_deg: 360], opts[:constants] || []))
    {:ok, state} = Sim.new(constants, map, opts[:seed] || 1, roster)
    state
  end

  defp places(rows) do
    for {row, y} <- Enum.with_index(rows),
        {char, x} <- row |> String.graphemes() |> Enum.with_index(),
        char =~ ~r/\d/,
        into: %{},
        do: {String.to_integer(char), [x, y]}
  end

  defp roster_entry(id, side) when side in [:a, :b], do: %{id: id, side: side, kind: :player}
  defp roster_entry(id, {kind, _}), do: %{id: id, side: :hostile, kind: kind}
  defp roster_entry(id, kind), do: %{id: id, side: :hostile, kind: kind}

  def board(rows), do: arena(rows, %{"a" => [], "b" => []}, [])

  defp post({_kind, opts}, tile) do
    %{"tile" => tile, "facing" => opts[:facing] || [0, 1], "route" => opts[:route] || [tile]}
  end

  defp post(_kind, tile), do: post({nil, []}, tile)

  # A map needs walls around it, and eight posts. The spare ones are in a sealed strip.
  defp arena(rows, starts, posts) do
    width = rows |> Enum.map(&String.length/1) |> Enum.max() |> max(8)
    floor = rows |> Enum.map(&String.replace(&1, ~r/\d/, ".")) |> Enum.map(&String.pad_trailing(&1, width, "#"))
    wall = String.duplicate("#", width)
    strip = length(rows) + 1
    spare = for x <- 0..7, do: post(nil, [x, strip])

    object = fn object -> %{"terrain" => "floor", "object" => object} end

    file = %{
      "levels" => [floor ++ [wall, String.pad_trailing("........", width, "#"), wall]],
      "palette" => %{"." => object.(nil), "#" => object.("wall"), "o" => object.("low_cover"), "+" => object.("door")},
      "starts" => starts,
      "posts" => posts ++ spare
    }

    {:ok, map} = Sim.load_map(Jason.encode!(file), File.read!(@types))
    map
  end

  @doc "A plan from its first steps. The rest are waits."
  def steps(steps, opts \\ []) do
    %{"hold" => opts[:hold] || false, "steps" => steps ++ List.duplicate(["wait"], 8 - length(steps))}
  end

  def draft(orders, opts \\ []), do: %{"hold" => opts[:hold] || false, "orders" => orders}

  def plan!(state, id, orders, opts \\ []) do
    {:ok, %{plan: plan}} = Sim.plan(state, id, draft(orders, opts))
    plan
  end

  def preview!(state, id, orders, opts \\ []) do
    {:ok, %{preview: preview}} = Sim.plan(state, id, draft(orders, opts))
    preview
  end

  @doc "Resolves a turn and returns the state after it."
  def play(state, plans \\ %{}), do: Sim.resolve(state, plans).state

  def tile(state, id), do: Tuple.to_list(state.characters[id].tile)
  def facing(state, id), do: Tuple.to_list(state.characters[id].facing)
  def health(state, id), do: state.characters[id].health
  def bank(state, id), do: state.characters[id].bank

  @doc "Where a character was after each step."
  def way(trace, id), do: Enum.map(trace, &Tuple.to_list(&1.characters[id].tile))

  @doc "`{step, shooter, target}` of every shot of a turn."
  def shots(trace), do: for(step <- trace, shot <- step.shots, do: {step.step, shot.shooter, shot.target})

  @doc "A turn of plans for everybody: orders for the players, rules for the hostiles."
  def random_plans(state, memories) do
    state.characters
    |> Enum.sort()
    |> Enum.reduce({%{}, memories}, fn {id, character}, {plans, memories} ->
      cond do
        character.health == 0 ->
          {plans, memories}

        character.side == :hostile ->
          {plan, memory} = Sim.hostile_plan(state, id, memories[id])
          {Map.put(plans, id, plan), Map.put(memories, id, memory)}

        true ->
          {Map.put(plans, id, random_plan(state, id)), memories}
      end
    end)
  end

  # Orders that the rules refuse are drawn again.
  defp random_plan(state, id) do
    hold = state.characters[id].cone != nil and :rand.uniform(2) == 1

    case Sim.plan(state, id, draft(random_orders(state.board), hold: hold)) do
      {:ok, %{plan: plan}} -> plan
      {:error, _} -> random_plan(state, id)
    end
  end

  def random_orders(board) do
    for _ <- 1..:rand.uniform(3) do
      tile = random_tile(board)

      case :rand.uniform(7) do
        1 -> ["go", tile]
        2 -> ["sprint", tile]
        3 -> ["go", [div(board.width, 2), div(board.height, 2)]]
        4 -> ["wait"]
        5 -> ["overwatch", tile, Enum.random(["narrow", "medium", "wide"])]
        6 -> ["shot", tile]
        7 -> ["face", tile]
      end
    end
  end

  def random_tile(board) do
    tile = {:rand.uniform(board.width) - 1, :rand.uniform(board.height) - 1}
    if Board.walkable?(board, tile), do: Tuple.to_list(tile), else: random_tile(board)
  end

  def full_roster do
    for(id <- 1..4, do: %{id: id, side: :a, kind: :player}) ++
      for(id <- 5..8, do: %{id: id, side: :b, kind: :player}) ++
      for {kind, id} <- Enum.with_index([:patrol, :hunter, :sentry, :hunter, :patrol, :sentry, :hunter, :patrol], 9) do
        %{id: id, side: :hostile, kind: kind}
      end
  end
end
