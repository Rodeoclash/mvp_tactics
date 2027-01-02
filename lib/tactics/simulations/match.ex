defmodule Tactics.Simulations.Match do
  @moduledoc false
  # Plays one match of bots and hostiles to its end, and keeps what the report counts. All of that is
  # read from the traces of the turns, so the rules know nothing of it.

  alias Tactics.Sim

  @type shot :: %{
          turn: pos_integer,
          shooter: Sim.char_id(),
          # Whether it broke a pane, and so was no shot at anybody
          pane: boolean,
          hit: boolean,
          # What it took of the health that the target had left
          damage: non_neg_integer,
          # Whom it killed. Of several hits in a step it is the one that took the last health, in the
          # order of the shooters' numbers, in which the rules roll
          killed: Sim.char_id() | nil,
          # In tiles, to where it ended
          distance: float
        }
  @type t :: %{
          outcome: :draw | {:won, Sim.side()},
          # Whether the last turn was over and nobody had won
          timed_out: boolean,
          turns: pos_integer,
          shots: [shot],
          deaths: [Sim.char_id()]
        }

  @spec play(Sim.constants(), Sim.game_map(), seed :: integer, Sim.roster(), max_turns :: pos_integer) :: t
  def play(constants, map, seed, roster, max_turns) do
    {:ok, state} = Sim.new(constants, map, seed, roster)

    match = %{
      sides: for(%{side: side} <- roster, side != :hostile, uniq: true, do: side),
      hostiles: for(%{id: id, side: :hostile} <- roster, do: id),
      guns: Map.new(Sim.guns(constants), &{&1.id, &1}),
      max_turns: max_turns
    }

    health = Map.new(roster, &{&1.id, Keyword.fetch!(constants, :health)})
    turn(match, state, %{}, 1, {[], [], health})
  end

  defp turn(match, state, memories, number, {shots, deaths, health}) do
    bots =
      for side <- match.sides, {id, planned} <- Sim.bot_plans(state, side, memories, %{}) do
        {id, planned.plan, planned.memory}
      end

    hostiles =
      for id <- match.hostiles do
        {plan, memory} = Sim.hostile_plan(state, id, memories[id])
        {id, plan, memory}
      end

    planned = bots ++ hostiles
    memories = for {id, _, memory} <- planned, into: memories, do: {id, memory}
    %{state: state, trace: trace} = Sim.resolve(state, for({id, plan, _} <- planned, into: %{}, do: {id, plan}))

    {fired, health} = Enum.flat_map_reduce(trace, health, &shots(match, number, &1, &2))
    kept = {[fired | shots], [Enum.flat_map(trace, & &1.deaths) | deaths], health}

    case Sim.outcome(state) do
      :running when number < match.max_turns -> turn(match, state, memories, number + 1, kept)
      :running -> finish(:draw, true, number, kept)
      outcome -> finish(outcome, false, number, kept)
    end
  end

  defp finish(outcome, timed_out, turns, {shots, deaths, _}) do
    %{
      outcome: outcome,
      timed_out: timed_out,
      turns: turns,
      shots: shots |> Enum.reverse() |> Enum.concat(),
      deaths: deaths |> Enum.reverse() |> Enum.concat()
    }
  end

  defp shots(match, turn, step, health) do
    Enum.map_reduce(step.shots, health, fn shot, health ->
      %{shooter: shooter, gun: gun, target: target, hit: hit, from: from, to: to} = shot
      left = Map.get(health, target, 0)
      damage = if hit, do: min(match.guns[gun].damage, left), else: 0

      shot = %{
        turn: turn,
        shooter: shooter,
        pane: shot.broke != nil,
        hit: hit,
        damage: damage,
        killed: if(damage > 0 and damage == left, do: target),
        distance: distance(from, to)
      }

      {shot, if(hit, do: %{health | target => left - damage}, else: health)}
    end)
  end

  defp distance({x1, y1}, {x2, y2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2)
end
