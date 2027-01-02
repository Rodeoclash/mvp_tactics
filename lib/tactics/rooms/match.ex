defmodule Tactics.Rooms.Match do
  @moduledoc false
  # A running match: the state of the rules, and what its squads have planned for the turn.
  # It calls the rules in order, and makes the payloads for a player or a squad.

  alias Tactics.Matches
  alias Tactics.Sim

  @enforce_keys [:constants, :map, :seed, :roster, :max_turns, :labels]
  defstruct @enforce_keys ++
              [
                # The one that the turn begins with, also while it is played back
                state: nil,
                turn: 1,
                # By squad, of `state`
                views: %{},
                # By living player and bot: `%{plan, preview}`, with the `draft` of a player, and the
                # `memory` of a bot for the turn after
                drafts: %{},
                # The players whose plans are locked in, and every living bot
                ready: MapSet.new(),
                # By hostile and bot, as the turn began
                memories: %{},
                # `%{state, trace}` once the turn is resolved
                result: nil,
                # By squad, of `result`
                playback: %{},
                # Latest first
                turns: []
              ]

  @type person :: %{id: Sim.char_id(), side: Sim.squad(), kind: :player | :bot, name: String.t(), gun: Sim.gun_id()}

  # Those that the client needs for labels.
  @shown_constants [:steps_per_turn, :move_max, :sight_arc_deg, :sight_range]

  # Keeps a cone that is up.
  @empty_draft %{"move" => nil, "aim" => nil}

  @doc """
  `people`, the players and bots, are numbered from 1. The hostiles get the numbers after them,
  and with those their posts, in an order that follows from the seed: everybody has seen the
  order of the lobby. The record keeps the roster as it was dealt, so a replay need not deal
  again.
  """
  @spec start([person], [Sim.kind()], keyword) :: %__MODULE__{}
  def start(people, kinds, opts) do
    hostiles =
      for {kind, id} <- kinds |> deal(Keyword.fetch!(opts, :seed)) |> Enum.with_index(length(people) + 1) do
        %{id: id, side: :hostile, kind: kind, gun: Sim.default_gun(opts[:constants], kind)}
      end

    roster = Enum.map(people, &Map.take(&1, [:id, :side, :kind, :gun])) ++ hostiles
    labels = Map.merge(Map.new(people, &{&1.id, &1.name}), Map.new(hostiles, &{&1.id, "H#{&1.id}"}))

    match = struct!(__MODULE__, [roster: roster, labels: labels] ++ opts)
    {:ok, state} = Sim.new(match.constants, Matches.load_map!(match.map), match.seed, roster)
    begin_turn(%{match | views: Map.new(people, &{&1.side, nil})}, state)
  end

  defp deal(kinds, seed) do
    {drawn, _} =
      Enum.map_reduce(kinds, :rand.seed_s(:exsss, seed), fn kind, random ->
        {number, random} = :rand.uniform_s(random)
        {{number, kind}, random}
      end)

    drawn |> Enum.sort() |> Enum.map(&elem(&1, 1))
  end

  defp begin_turn(match, state) do
    match = %{
      match
      | state: state,
        views: Map.new(match.views, fn {side, _} -> {side, Sim.view(state, side)} end),
        result: nil,
        playback: %{}
    }

    drafts =
      Map.new(living(match), fn id ->
        {:ok, planned} = Sim.plan(state, id, @empty_draft)
        {id, Map.put(planned, :draft, @empty_draft)}
      end)

    # The bots plan at once and go ahead, so that their squad sees it while planning.
    bots = for {side, _} <- match.views, planned <- plan_bots(match, side, drafts), into: %{}, do: planned
    %{match | drafts: Map.merge(drafts, bots), ready: MapSet.new(Map.keys(bots))}
  end

  # What the bots of a squad do about the drafts of its players.
  defp plan_bots(match, side, drafts) do
    Sim.bot_plans(match.state, side, match.memories, for({id, %{draft: draft}} <- drafts, into: %{}, do: {id, draft}))
  end

  @doc "The players who are alive as the turn begins."
  def living(match), do: for({_, view} <- match.views, %{id: id, kind: :player, alive: true} <- view.own, do: id)

  def phase(%{result: nil}), do: :planning
  def phase(_match), do: :action

  @doc """
  Keeps a draft of a player if the rules allow it, and lets the bots of the squad plan anew. Returns
  its preview, and what to tell of each bot whose own changed by it.
  """
  def draft(match, id, side, draft) do
    with {:ok, planned} <- Sim.plan(match.state, id, draft) do
      drafts = Map.put(match.drafts, id, Map.put(planned, :draft, draft))
      bots = plan_bots(match, side, drafts)

      changed =
        for {bot, %{preview: preview}} <- Enum.sort(bots),
            preview != drafts[bot].preview,
            do: %{id: bot, preview: preview}

      {:ok, planned.preview, changed, %{match | drafts: Map.merge(drafts, bots)}}
    end
  end

  def probe(match, id, draft) do
    with {:ok, %{preview: preview}} <- Sim.plan(match.state, id, draft), do: {:ok, preview}
  end

  def put_ready(match, id, true), do: %{match | ready: MapSet.put(match.ready, id)}
  def put_ready(match, id, false), do: %{match | ready: MapSet.delete(match.ready, id)}

  def ready?(match, id), do: id in match.ready

  @doc "Plays the turn. Players who are not `connected` stay, with their cone if one is up, whatever they had planned."
  def resolve(match, connected) do
    %{state: state, drafts: drafts, memories: memories, turns: turns} = match

    away = living(match) -- connected

    plans =
      Map.new(drafts, fn {id, %{plan: plan}} ->
        {id, if(id in away, do: Sim.empty_plan(), else: plan)}
      end)

    hostile = for %{id: id, side: :hostile} <- match.roster, do: {id, Sim.hostile_plan(state, id, memories[id])}
    plans = Map.merge(plans, Map.new(hostile, fn {id, {plan, _}} -> {id, plan} end))

    remembered =
      for({id, %{memory: memory}} <- drafts, do: {id, memory}) ++ for({id, {_, memory}} <- hostile, do: {id, memory})

    result = Sim.resolve(state, plans)

    %{
      match
      | result: result,
        memories: Enum.into(remembered, memories),
        playback: Map.new(match.views, fn {side, _} -> {side, Sim.trace_view(state, result.trace, side)} end),
        turns: [%{plans: plans, hash: Sim.hash(result.state)} | turns]
    }
  end

  @doc "Goes on once the turn has been played back. A match that has ended is left as it is."
  def advance(match) do
    %{result: %{state: state}, turn: turn, max_turns: max_turns} = match

    case Sim.outcome(state) do
      :running when turn < max_turns -> {:running, begin_turn(%{match | turn: turn + 1}, state)}
      :running -> {:ended, :draw}
      outcome -> {:ended, outcome}
    end
  end

  def record(match, outcome, build) do
    match
    |> Map.take([:constants, :map, :seed, :roster])
    |> Map.merge(%{turns: Enum.reverse(match.turns), outcome: outcome, build: build})
  end

  def planning_payload(match, id, side, seconds_left, step_ms) do
    %{views: %{^side => view}, drafts: drafts} = match
    own = drafts[id]

    %{
      turn: match.turn,
      max_turns: match.max_turns,
      max_health: match.constants[:health],
      constants: Map.new(Keyword.take(match.constants, @shown_constants)),
      guns: Sim.guns(match.constants),
      you: id,
      alive: own != nil,
      names: names(match, [view]),
      view: view,
      draft: own && own.draft,
      preview: own && own.preview,
      team: team(view, id, drafts),
      ready: ready(match, side),
      seconds_left: seconds_left,
      step_ms: step_ms,
      reach: Sim.reach(match.state, id)
    }
  end

  # The living ones only: the dead have no draft.
  defp team(view, id, drafts) do
    for %{id: mate} <- view.own, mate != id, %{preview: preview} <- [drafts[mate]] do
      %{id: mate, preview: preview}
    end
  end

  def action_payload(match, side, step_ms) do
    steps = match.playback[side]
    %{turn: match.turn, names: names(match, steps), steps: steps, step_ms: step_ms}
  end

  def ended_payload(match, side, outcome), do: %{outcome: outcome, view: Sim.view(match.result.state, side)}

  @doc "Those of the squad who are ready."
  def ready(match, side) do
    for %{id: id} <- match.views[side].own, id in match.ready, do: id
  end

  # Of those in `seen`, which has views or step views, and of nobody else: that there is
  # somebody is a secret.
  defp names(match, seen) do
    ids =
      for part <- seen,
          key <- [:own, :enemies, :ghosts, :trails, :bodies, :deaths],
          %{id: id} <- Map.get(part, key, []),
          do: id

    Map.take(match.labels, ids)
  end
end
