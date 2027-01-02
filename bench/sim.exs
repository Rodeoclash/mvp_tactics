# Times the rules on office01 with 16 characters, in the middle of a match. Run it with
# `just bench`.

alias Tactics.Sim

:rand.seed(:exsss, 1)

{:ok, map} = Sim.load_map(File.read!("priv/maps/office01.json"), File.read!("priv/types.json"))

# Nobody dies, so that every turn has 16 characters who act.
constants = :tactics |> Application.fetch_env!(Sim) |> Keyword.fetch!(:constants) |> Keyword.put(:health, 1_000_000)

guns = Enum.map(Sim.guns(constants), & &1.id)
kinds = [:patrol, :hunter, :sentry, :hunter, :patrol, :sentry, :hunter, :patrol]

# Each squad has three players and a bot.
bots = [4, 8]
players = [1, 2, 3, 5, 6, 7]

roster =
  for id <- 1..8 do
    kind = if id in bots, do: :bot, else: :player
    gun = if id in bots, do: Sim.default_gun(constants, :bot), else: Enum.at(guns, rem(id, 3))
    %{id: id, side: if(id <= 4, do: :a, else: :b), kind: kind, gun: gun}
  end ++
    for {kind, id} <- Enum.with_index(kinds, 9) do
      %{id: id, side: :hostile, kind: kind, gun: Sim.default_gun(constants, kind)}
    end

# A move of at least three tiles towards the middle of the map and then an aim, drawn again
# until the rules allow it.
draft = fn draft, state, id ->
  candidate = %{
    "move" => [Enum.random(8..27), Enum.random(1..22)],
    "aim" => [Enum.random(0..35), Enum.random(0..23)]
  }

  case Sim.plan(state, id, candidate) do
    {:ok, %{plan: plan, preview: %{move: %{steps: steps}}}} when steps >= 3 -> {candidate, plan}
    _ -> draft.(draft, state, id)
  end
end

plan_bots = fn state, memories, drafts ->
  drafts = Map.new(drafts, fn {id, {draft, _plan}} -> {id, draft} end)
  Map.merge(Sim.bot_plans(state, :a, memories, drafts), Sim.bot_plans(state, :b, memories, drafts))
end

turn = fn _, {state, memories} ->
  drafts = Map.new(players, &{&1, draft.(draft, state, &1)})
  planned = plan_bots.(state, memories, drafts)
  bots = Map.new(planned, fn {id, %{plan: plan, memory: memory}} -> {id, {plan, memory}} end)
  ruled = Map.merge(bots, Map.new(9..16, &{&1, Sim.hostile_plan(state, &1, memories[&1])}))

  plans =
    Map.merge(
      Map.new(drafts, fn {id, {_draft, plan}} -> {id, plan} end),
      Map.new(ruled, fn {id, {plan, _memory}} -> {id, plan} end)
    )

  %{state: after_turn, trace: trace} = Sim.resolve(state, plans)
  scene = %{state: state, drafts: drafts, memories: memories, plans: plans, trace: trace}
  {scene, {after_turn, Map.new(ruled, fn {id, {_plan, memory}} -> {id, memory} end)}}
end

scenes =
  Enum.flat_map(1..5, fn seed ->
    {:ok, state} = Sim.new(constants, map, seed, roster)
    {scenes, _} = Enum.map_reduce(1..12, {state, %{}}, turn)
    Enum.drop(scenes, 4)
  end)

# The same scene with bots in the place of the players.
alone = fn state ->
  characters =
    Map.new(state.characters, fn {id, character} ->
      {id, if(character.side == :hostile, do: character, else: %{character | kind: :bot, gun: "smg"})}
    end)

  %{state | characters: characters}
end

shots = scenes |> Enum.flat_map(& &1.trace) |> Enum.map(&length(&1.shots)) |> Enum.sum()
IO.puts("#{length(scenes)} turns, #{div(shots, length(scenes))} shots in each on average\n")

Benchee.run(
  %{
    "resolve/2, one turn" => fn %{state: state, plans: plans} -> Sim.resolve(state, plans) end,
    "plan/3, a move and an aim" => fn %{state: state, id: id, draft: draft} -> Sim.plan(state, id, draft) end,
    "hostile_plan/3, one hostile" => fn %{state: state, hostile: id, memory: memory} ->
      Sim.hostile_plan(state, id, memory)
    end,
    "bot_plans/4, one squad with a bot" => fn %{state: state, memories: memories, orders: orders, side: side} ->
      Sim.bot_plans(state, side, memories, orders)
    end,
    "bot_plans/4, a squad of four bots" => fn %{alone: alone, memories: memories, side: side} ->
      Sim.bot_plans(alone, side, memories, %{})
    end,
    "view/2 and trace_view/3, one squad" => fn %{state: state, trace: trace, side: side} ->
      {Sim.view(state, side), Sim.trace_view(state, trace, side)}
    end
  },
  before_each: fn _ ->
    scene = Enum.random(scenes)
    id = Enum.random(players)
    hostile = Enum.random(9..16)
    {draft, _plan} = scene.drafts[id]

    Map.merge(scene, %{
      id: id,
      draft: draft,
      orders: Map.new(scene.drafts, fn {id, {draft, _plan}} -> {id, draft} end),
      alone: alone.(scene.state),
      hostile: hostile,
      memory: scene.memories[hostile],
      side: Enum.random([:a, :b])
    })
  end,
  warmup: 2,
  time: 8,
  memory_time: 2
)
