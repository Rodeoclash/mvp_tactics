defmodule Tactics.Sim.Resolver do
  @moduledoc false
  # Resolves a turn, by section 7 of the spec.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.Movement
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Rules
  alias Tactics.Sim.State

  @type id :: pos_integer
  @type shot :: %{
          shooter: id,
          from: Board.tile(),
          to: Board.tile(),
          # Whether the shot gets to the tile: within range, and in sight of the shooter, who
          # has to face it
          arrives: boolean,
          target: id | nil,
          pct: 0..100 | nil,
          hit: boolean
        }
  @type step :: %{
          step: pos_integer,
          # After the step, with the cones that were armed during it, and the points left
          characters: %{id => map},
          actions: %{id => Plan.step()},
          moves: %{id => Movement.result()},
          doors: Board.open(),
          shots: [shot],
          deaths: [id],
          # As of the moment after the moves, and with the deaths of the step
          knowledge: Knowledge.t()
        }

  @spec resolve(State.t(), %{id => Plan.t()}) :: %{state: State.t(), trace: [step]}
  def resolve(state, plans) do
    %{constants: constants} = state
    plans = check_plans(state, plans)

    characters = Map.new(state.characters, fn {id, character} -> {id, begin_turn(constants, character, plans[id])} end)

    turn = %{
      characters: characters,
      doors: state.doors,
      random: :rand.seed_s(state.random),
      knowledge: Knowledge.begin_turn(state.knowledge, characters, state.turn)
    }

    steps = plans |> Enum.map(fn {id, plan} -> Enum.map(plan["steps"], &{id, &1}) end) |> Enum.zip_with(&Map.new/1)
    steps = if steps == [], do: List.duplicate(%{}, constants.steps_per_turn), else: steps

    {trace, turn} = steps |> Enum.with_index(1) |> Enum.map_reduce(turn, &step(state, &1, &2))

    characters = Map.new(turn.characters, fn {id, character} -> {id, end_turn(constants, character)} end)

    %{
      trace: trace,
      state: %{
        state
        | turn: state.turn + 1,
          characters: characters,
          doors: turn.doors,
          random: :rand.export_seed_s(turn.random),
          knowledge: Knowledge.settle(turn.knowledge, constants, state.board, turn.doors, characters)
      }
    }
  end

  # The plans of the living, each of them checked. Those of the dead do not matter.
  defp check_plans(state, plans) do
    case Map.keys(plans) -- Map.keys(state.characters) do
      [] -> :ok
      unknown -> raise ArgumentError, "plans for unknown characters: #{inspect(unknown)}"
    end

    for character <- State.living(state.characters), into: %{} do
      plan = plans |> Map.get_lazy(character.id, fn -> Plan.empty(state.constants, character) end) |> Plan.settle()

      case Plan.check(state.constants, state.board, character, plan) do
        :ok -> {character.id, plan}
        {:error, reason} -> raise ArgumentError, "invalid plan for character #{character.id}: #{reason}"
      end
    end
  end

  defp begin_turn(_constants, character, nil), do: Map.put(character, :points, 0)

  defp begin_turn(constants, character, plan) do
    {:ok, points} = Plan.points(constants, character, plan["hold"])
    character = Map.put(character, :points, points)
    if plan["hold"], do: character, else: %{character | cone: nil}
  end

  defp end_turn(constants, character) do
    {points, character} = Map.pop!(character, :points)
    bank = if character.health > 0, do: min(points, constants.bank_max), else: 0
    %{character | bank: bank}
  end

  defp step(state, {actions, number}, turn) do
    %{constants: constants, board: board} = state

    actions = Map.filter(actions, fn {id, _} -> turn.characters[id].health > 0 end)
    characters = Enum.reduce(actions, turn.characters, &begin_step(constants, &1, &2))

    moves = move(board, turn.doors, characters, actions)
    characters = Enum.reduce(moves, characters, &put_move/2)
    characters = Enum.reduce(actions, characters, &turn/2)
    doors = for {_, %{opened: door}} <- moves, door != nil, into: turn.doors, do: door

    knowledge = Knowledge.observe(turn.knowledge, constants, board, doors, characters, {state.turn, number})

    {shots, random} = shoot(constants, board, doors, characters, actions, moves, turn.random)
    {characters, deaths} = damage(characters, shots, constants.shot_damage)
    knowledge = Knowledge.witness(knowledge, characters, deaths)

    record = %{
      step: number,
      characters: characters,
      actions: actions,
      moves: moves,
      doors: doors,
      shots: shots,
      deaths: deaths,
      knowledge: knowledge
    }

    characters = Enum.reduce(actions, characters, &arm(constants, &1, &2))
    {record, %{characters: characters, doors: doors, random: random, knowledge: knowledge}}
  end

  defp begin_step(_constants, {_id, ["wait"]}, characters), do: characters

  defp begin_step(constants, {id, [action | _] = step}, characters) do
    character = Map.fetch!(characters, id)
    bank = if action == "sprint", do: character.bank - 1, else: character.bank
    points = character.points - Plan.cost(constants, step)
    %{characters | id => %{character | cone: nil, points: points, bank: bank}}
  end

  defp move(board, doors, characters, actions) do
    tiles = for character <- State.living(characters), into: %{}, do: {character.id, character.tile}

    intents =
      for {id, action} <- actions, intent = intent(action), into: %{} do
        {id, intent}
      end

    Movement.resolve(board, doors, tiles, intents)
  end

  defp intent(["move", [dx, dy]]), do: {:walk, [{dx, dy}]}
  defp intent(["sprint", [[dx1, dy1], [dx2, dy2]]]), do: {:walk, [{dx1, dy1}, {dx2, dy2}]}
  defp intent(["open", [dx, dy]]), do: {:open, {dx, dy}}
  defp intent(_), do: nil

  # Who got nowhere keeps facing as before.
  defp put_move({_id, %{facing: nil}}, characters), do: characters

  defp put_move({id, %{path: path, facing: facing}}, characters) do
    character = Map.fetch!(characters, id)
    %{characters | id => %{character | tile: List.last(path, character.tile), facing: facing}}
  end

  # Towards the tile from where the character stands now. On the tile itself there is nothing
  # to turn to.
  defp turn({id, ["face", [x, y]]}, characters) do
    character = Map.fetch!(characters, id)
    %{characters | id => %{character | facing: Board.direction(character.tile, {x, y}) || character.facing}}
  end

  defp turn(_action, characters), do: characters

  # One after the other by number, because that is the order of the rolls. They all count as
  # fired at the same time: nobody is hurt before all have fired.
  defp shoot(constants, board, doors, characters, actions, moves, random) do
    living = characters |> State.living() |> Enum.sort_by(& &1.id)

    Enum.flat_map_reduce(living, random, fn shooter, random ->
      enemies = Enum.filter(living, &(&1.side != shooter.side))

      case aim(constants, board, doors, shooter, actions[shooter.id], enemies) do
        nil ->
          {[], random}

        {to, arrives, target} ->
          {roll, random} = :rand.uniform_s(100, random)
          pct = target && Rules.hit_chance(constants, board, shooter.tile, to, moved(moves[target]))

          shot = %{
            shooter: shooter.id,
            from: shooter.tile,
            to: to,
            arrives: arrives,
            target: target,
            pct: pct,
            hit: pct != nil and roll <= pct
          }

          {[shot], random}
      end
    end)
  end

  defp aim(constants, board, doors, shooter, ["shot", [x, y]], enemies) do
    arrives = Rules.reaches?(constants, board, doors, shooter, {x, y})
    target = if arrives, do: Enum.find(enemies, &(&1.tile == {x, y}))
    {{x, y}, arrives, target && target.id}
  end

  defp aim(_constants, _board, _doors, %{cone: nil}, _action, _enemies), do: nil

  defp aim(constants, board, doors, shooter, _action, enemies) do
    enemies
    |> Enum.filter(&Rules.in_cone?(constants, board, doors, shooter, shooter.cone, &1.tile))
    |> Enum.min_by(&{Board.distance_squared(shooter.tile, &1.tile), &1.id}, fn -> nil end)
    |> case do
      nil -> nil
      enemy -> {enemy.tile, true, enemy.id}
    end
  end

  defp moved(%{path: [_, _]}), do: :sprinted
  defp moved(%{path: [_]}), do: :walked
  defp moved(_), do: :no

  defp damage(characters, shots, damage) do
    hits = shots |> Enum.filter(& &1.hit) |> Enum.frequencies_by(& &1.target)

    Enum.reduce(Enum.sort(hits), {characters, []}, fn {id, count}, {characters, deaths} ->
      character = characters[id]
      health = max(character.health - count * damage, 0)

      if health == 0,
        do: {%{characters | id => %{character | health: 0, cone: nil}}, deaths ++ [id]},
        else: {%{characters | id => %{character | health: health}}, deaths}
    end)
  end

  # The target has to be in the arc as the setup begins. Nobody turns during a setup, so that
  # is the same as now. If it is not, because a move before was stopped, the setup was for
  # nothing.
  defp arm(constants, {id, ["overwatch", [x, y], width, n]}, characters) do
    character = Map.fetch!(characters, id)

    if n == Rules.setup(constants, width) and character.health > 0 and Rules.faces?(constants, character, {x, y}),
      do: %{characters | id => %{character | cone: %{target: {x, y}, width: width}}},
      else: characters
  end

  defp arm(_constants, _action, characters), do: characters
end
