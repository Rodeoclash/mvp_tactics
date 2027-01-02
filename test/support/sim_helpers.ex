defmodule Tactics.SimHelpers do
  @moduledoc false
  # Small matches drawn in text. Digits are characters on floor, by number:
  #
  #     start(["1..2"], %{1 => :a, 2 => :b})
  #
  # A hostile is its archetype, or `{archetype, facing: [1, 0], route: [[x, y], ...]}`. A bot is
  # `{:bot, :a}`.
  #
  # Everybody sees all round, unless the constants say otherwise, so that only the tests
  # about facing have to think of it. The constants of `constants/1` are the live ones.

  alias Tactics.Sim
  alias Tactics.Sim.Board

  @types "priv/types.json"

  # No chance involved: every shot hits.
  @certain [hit_max_pct: 100, cover_penalty_pct: 0, moving_penalty_pct: 0]

  def constants(overrides \\ []) do
    :tactics |> Application.fetch_env!(Sim) |> Keyword.fetch!(:constants) |> Keyword.merge(overrides)
  end

  def certain(overrides \\ []) do
    [guns: guns(%{"near_pct" => 100, "far_pct" => 100})] |> Keyword.merge(@certain) |> Keyword.merge(overrides)
  end

  @doc "The live guns, with something changed in all of them."
  def guns(changes), do: for(gun <- constants()[:guns], do: Map.merge(gun, changes))

  @doc "The squads that there are, from the config."
  def squads, do: :tactics |> Application.fetch_env!(Sim) |> Keyword.fetch!(:squads)

  def yard01, do: map("yard01")
  def office01, do: map("office01")

  defp map(name) do
    {:ok, map} = Sim.load_map(File.read!("priv/maps/#{name}.json"), File.read!(@types), squads())
    map
  end

  @doc """
  Options are `:constants`, `:seed`, and by id `:facing` of the players and bots, which is east
  if not given, and `:guns`.
  """
  def start(rows, people, opts \\ []) do
    places = places(rows)
    ids = Enum.sort(Map.keys(people))
    facing = opts[:facing] || %{}

    starts = fn side ->
      for id <- ids, squad(people[id]) == side, do: %{"tile" => places[id], "facing" => facing[id] || [1, 0]}
    end

    posts = for id <- ids, squad(people[id]) == nil, do: post(people[id], places[id])

    map = arena(rows, starts, posts)

    constants = constants(Keyword.merge([sight_arc_deg: 360], opts[:constants] || []))

    roster =
      for id <- ids do
        entry = roster_entry(id, people[id])
        Map.put(entry, :gun, opts[:guns][id] || Sim.default_gun(constants, entry.kind))
      end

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

  defp squad({:bot, side}), do: side
  defp squad(person), do: if(person in squads(), do: person)

  defp roster_entry(id, {:bot, side}), do: %{id: id, side: side, kind: :bot}
  defp roster_entry(id, {kind, _}), do: %{id: id, side: :hostile, kind: kind}

  defp roster_entry(id, person) do
    if squad(person), do: %{id: id, side: person, kind: :player}, else: %{id: id, side: :hostile, kind: person}
  end

  def board(rows), do: arena(rows, fn _ -> [] end, [])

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
      "name" => "Arena",
      "levels" => [floor ++ [wall, String.pad_trailing("........", width, "#"), wall]],
      "palette" => %{
        "." => object.(nil),
        "#" => object.("wall"),
        "o" => object.("low_cover"),
        "+" => object.("door"),
        "=" => object.("glass")
      },
      "starts" => Map.new(squads(), &{&1, starts.(&1)}),
      "posts" => posts ++ spare
    }

    {:ok, map} = Sim.load_map(Jason.encode!(file), File.read!(@types), squads())
    map
  end

  @doc "A plan as the rules play it, from directions. It need not be one that a draft can give."
  def way(directions, aim \\ nil), do: %{"move" => directions, "aim" => aim}

  def draft(move, aim \\ nil), do: %{"move" => move, "aim" => aim}

  def plan!(state, id, move, aim \\ nil) do
    {:ok, %{plan: plan}} = Sim.plan(state, id, draft(move, aim))
    plan
  end

  def preview!(state, id, move, aim \\ nil) do
    {:ok, %{preview: preview}} = Sim.plan(state, id, draft(move, aim))
    preview
  end

  @doc "Resolves a turn and returns the state after it."
  def play(state, plans \\ %{}), do: Sim.resolve(state, plans).state

  def tile(state, id), do: Tuple.to_list(state.characters[id].tile)
  def facing(state, id), do: Tuple.to_list(state.characters[id].facing)
  def health(state, id), do: state.characters[id].health
  def cone(state, id), do: state.characters[id].cone

  @doc "Where a character was after each step."
  def tiles(trace, id), do: Enum.map(trace, &Tuple.to_list(&1.characters[id].tile))

  @doc "What a character did in each step."
  def actions(trace, id), do: Enum.map(trace, & &1.actions[id])

  @doc "`{step, shooter, target}` of every shot of a turn."
  def shots(trace), do: for(step <- trace, shot <- step.shots, do: {step.step, shot.shooter, shot.target})

  @doc "A turn of plans for everybody: drawn at random for the players, rules for the others."
  def random_plans(state, memories) do
    living = for {id, character} <- Enum.sort(state.characters), character.health > 0, do: {id, character}
    drafts = for {id, %{kind: :player}} <- living, into: %{}, do: {id, random_taken_draft(state, id)}
    players = Map.new(drafts, fn {id, draft} -> {id, state |> Sim.plan(id, draft) |> elem(1)} end)
    bots = plan_bots(state, memories, drafts)

    hostiles =
      for {id, %{side: :hostile}} <- living, into: %{} do
        {plan, memory} = Sim.hostile_plan(state, id, memories[id])
        {id, %{plan: plan, memory: memory}}
      end

    planned = players |> Map.merge(bots) |> Map.merge(hostiles)
    remembered = for {id, %{memory: memory}} <- planned, into: memories, do: {id, memory}
    {Map.new(planned, fn {id, %{plan: plan}} -> {id, plan} end), remembered}
  end

  @doc "What the bots of all squads plan."
  def plan_bots(state, memories, drafts \\ %{}) do
    for side <- squads(), planned <- Sim.bot_plans(state, side, memories, drafts), into: %{}, do: planned
  end

  @doc "A random draft that the rules take."
  def random_taken_draft(state, id) do
    draft = random_draft(state.board)

    case Sim.plan(state, id, draft) do
      {:ok, _} -> draft
      {:error, _} -> random_taken_draft(state, id)
    end
  end

  @doc "A move in two of three, half of them to the middle of the map, and an aim in two of three."
  def random_draft(board) do
    move = Enum.random([nil, random_tile(board), [div(board.width, 2), div(board.height, 2)]])
    aim = Enum.random([nil, random_tile(board), random_tile(board)])
    draft(move, aim)
  end

  @doc "Whether somebody sees a tile by the arc and the range of the match, worked out without what it remembers."
  def looks_at?(state, doors, eye, tile) do
    %{sight_arc_deg: arc, sight_range: range} = state.constants
    Board.in_arc?(eye.facing, arc, eye.tile, tile) and Board.sees?(state.board, doors, eye.tile, tile, range)
  end

  @doc """
  The panes that somebody in `watchers` knows to be broken after a step: the broken ones in sight,
  those that break in sight, and those that they break themselves. Worked out from the truth.
  """
  def panes_learned(state, step, watchers) do
    ids = Enum.map(watchers, & &1.id)
    sees? = fn tile -> Enum.any?(watchers, &looks_at?(state, step.open, &1, tile)) end
    breaking = for %{broke: pane, shooter: id} <- step.shots, pane != nil, id in ids or sees?.(pane), do: pane
    MapSet.new(breaking ++ for(tile <- step.open, sees?.(tile), do: tile))
  end

  @doc """
  The tiles of the shots of a step that somebody in `listeners` heard without any of them seeing
  the shooter, worked out from the truth. `listeners` are as they were in the step.
  """

  def unseen_shots(state, step, listeners) do
    guns = state.constants.guns

    tiles =
      for shot <- step.shots,
          shot.shooter not in Enum.map(listeners, & &1.id),
          Enum.any?(listeners, &Board.within?(&1.tile, shot.from, guns[shot.gun].loud)),
          not Enum.any?(listeners, &looks_at?(state, step.open, &1, shot.from)),
          do: shot.from

    Enum.sort(tiles)
  end

  def random_tile(board) do
    tile = {:rand.uniform(board.width) - 1, :rand.uniform(board.height) - 1}
    if Board.walkable?(board, MapSet.new(), tile), do: Tuple.to_list(tile), else: random_tile(board)
  end

  @doc "As many as there can be. Each squad has three players and then a bot, and the hostiles come last."
  def full_roster do
    seats = for side <- squads(), kind <- [:player, :player, :player, :bot], do: {side, kind}
    kinds = [:patrol, :hunter, :hunter, :patrol, :patrol, :hunter, :hunter, :patrol]
    hostiles = for kind <- kinds, do: {:hostile, kind}
    guns = Enum.map(constants()[:guns], & &1["id"])

    for {{side, kind}, id} <- Enum.with_index(seats ++ hostiles, 1) do
      # Every gun is in each squad.
      gun = if kind == :player, do: Enum.at(guns, rem(id, 3)), else: Sim.default_gun(constants(), kind)
      %{id: id, side: side, kind: kind, gun: gun}
    end
  end
end
