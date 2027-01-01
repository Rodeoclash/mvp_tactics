# Times the rules on yard01 with 16 characters, in the middle of a match. Run it with
# `just bench`.

alias Tactics.Sim

:rand.seed(:exsss, 1)

{:ok, map} = Sim.load_map(File.read!("priv/maps/yard01.json"), File.read!("priv/types.json"))

# Nobody dies, so that every turn has 16 characters who act.
constants = :tactics |> Application.fetch_env!(Sim) |> Keyword.fetch!(:constants) |> Keyword.put(:health, 1_000_000)

kinds = [:patrol, :hunter, :sentry, :hunter, :patrol, :sentry, :hunter, :patrol]

roster =
  for(id <- 1..4, do: %{id: id, side: :a, kind: :player}) ++
    for(id <- 5..8, do: %{id: id, side: :b, kind: :player}) ++
    for({kind, id} <- Enum.with_index(kinds, 9), do: %{id: id, side: :hostile, kind: kind})

widths = ["narrow", "medium", "wide"]

# A walk into the middle of the map and then a cone, drawn again until the rules allow it
# and it fills more than half of the turn.
draft = fn draft, state, id ->
  orders = [
    [Enum.random(["go", "sprint"]), [Enum.random(8..27), Enum.random(1..22)]],
    ["overwatch", [Enum.random(0..35), Enum.random(0..23)], Enum.random(widths)]
  ]

  candidate = %{"hold" => false, "orders" => orders}

  case Sim.plan(state, id, candidate) do
    {:ok, %{plan: plan, preview: %{orders: [%{steps: steps}, _]}}} when steps >= 3 -> {candidate, plan}
    _ -> draft.(draft, state, id)
  end
end

turn = fn _, {state, memories} ->
  drafts = Map.new(1..8, &{&1, draft.(draft, state, &1)})
  hostile = Map.new(9..16, &{&1, Sim.hostile_plan(state, &1, memories[&1])})

  plans =
    Map.new(Map.merge(drafts, hostile), fn
      {id, {_draft, plan}} when id <= 8 -> {id, plan}
      {id, {plan, _memory}} -> {id, plan}
    end)

  %{state: after_turn, trace: trace} = Sim.resolve(state, plans)
  scene = %{state: state, drafts: drafts, memories: memories, plans: plans, trace: trace}
  {scene, {after_turn, Map.new(hostile, fn {id, {_plan, memory}} -> {id, memory} end)}}
end

scenes =
  Enum.flat_map(1..5, fn seed ->
    {:ok, state} = Sim.new(constants, map, seed, roster)
    {scenes, _} = Enum.map_reduce(1..12, {state, %{}}, turn)
    Enum.drop(scenes, 4)
  end)

shots = scenes |> Enum.flat_map(& &1.trace) |> Enum.map(&length(&1.shots)) |> Enum.sum()
IO.puts("#{length(scenes)} turns, #{div(shots, length(scenes))} shots in each on average\n")

Benchee.run(
  %{
    "resolve/2, one turn" => fn %{state: state, plans: plans} -> Sim.resolve(state, plans) end,
    "plan/3, a walk and a cone" => fn %{state: state, id: id, draft: draft} -> Sim.plan(state, id, draft) end,
    "hostile_plan/3, one hostile" => fn %{state: state, hostile: id, memory: memory} ->
      Sim.hostile_plan(state, id, memory)
    end,
    "view/2 and trace_view/3, one squad" => fn %{state: state, trace: trace, side: side} ->
      {Sim.view(state, side), Sim.trace_view(state, trace, side)}
    end
  },
  before_each: fn _ ->
    scene = Enum.random(scenes)
    id = Enum.random(1..8)
    hostile = Enum.random(9..16)
    {draft, _plan} = scene.drafts[id]

    Map.merge(scene, %{
      id: id,
      draft: draft,
      hostile: hostile,
      memory: scene.memories[hostile],
      side: Enum.random([:a, :b])
    })
  end,
  warmup: 2,
  time: 8,
  memory_time: 2
)
