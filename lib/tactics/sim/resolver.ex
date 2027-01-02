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
          gun: Rules.gun_id(),
          from: Board.tile(),
          # Where it ends: at the target, or at the pane that it breaks
          to: Board.tile(),
          # Nobody if it broke a pane
          target: id | nil,
          pct: 0..100,
          hit: boolean,
          broke: Board.tile() | nil
        }
  @type step :: %{
          step: pos_integer,
          # After the moves and the shots. A cone whose arming ends with the step still has a
          # step to go here, because it could not fire in it
          characters: %{id => map},
          # Of the living: "move", "open", "arm", "armed", or "idle"
          actions: %{id => String.t()},
          moves: %{id => Movement.result()},
          # As the shots were fired. A pane that one of them broke is open from the next step on
          open: Board.open(),
          shots: [shot],
          deaths: [id],
          # As of the moment after the moves, and with the shots and the deaths of the step
          knowledge: Knowledge.t()
        }

  @spec resolve(State.t(), %{id => Plan.t()}) :: %{state: State.t(), trace: [step]}
  def resolve(state, plans) do
    %{constants: constants} = state

    turn = %{
      characters: state.characters,
      # What is left of each plan: the way still to go, and the aim if it has not begun
      orders: orders(state, plans),
      open: state.open,
      random: :rand.seed_s(state.random),
      knowledge: Knowledge.begin_turn(state.knowledge, state.characters, state.turn)
    }

    {trace, turn} = Enum.map_reduce(1..constants.steps_per_turn, turn, &step(state, &1, &2))

    # An aim that the move left no step for begins with the next turn.
    characters =
      Map.new(turn.characters, fn {id, character} ->
        {id, take_aim(constants, character, turn.orders[id] || %{aim: nil})}
      end)

    %{
      trace: trace,
      state: %{
        state
        | turn: state.turn + 1,
          characters: characters,
          open: turn.open,
          random: :rand.export_seed_s(turn.random),
          knowledge: Knowledge.settle(turn.knowledge, constants, state.board, turn.open, characters)
      }
    }
  end

  # Of the living, each of them checked. The plans of the dead do not matter.
  defp orders(state, plans) do
    case Map.keys(plans) -- Map.keys(state.characters) do
      [] -> :ok
      unknown -> raise ArgumentError, "plans for unknown characters: #{inspect(unknown)}"
    end

    for character <- State.living(state.characters), into: %{} do
      plan = Map.get_lazy(plans, character.id, &Plan.empty/0)

      if not Plan.valid?(state.constants, state.board, plan) do
        raise ArgumentError, "invalid plan for character #{character.id}: #{inspect(plan)}"
      end

      {character.id, %{way: Enum.map(plan["move"], &List.to_tuple/1), aim: plan["aim"] && List.to_tuple(plan["aim"])}}
    end
  end

  defp step(state, number, turn) do
    %{constants: constants, board: board} = state

    orders = Map.filter(turn.orders, fn {id, _} -> turn.characters[id].health > 0 end)
    characters = Enum.reduce(orders, turn.characters, &begin_step(constants, &1, &2))
    orders = Map.new(orders, fn {id, order} -> {id, if(order.way == [], do: %{order | aim: nil}, else: order)} end)

    directions = for {id, %{way: [direction | _]}} <- orders, into: %{}, do: {id, direction}
    tiles = for character <- State.living(characters), into: %{}, do: {character.id, character.tile}
    moves = Movement.resolve(board, turn.open, tiles, directions)
    characters = Enum.reduce(moves, characters, &put_move(&1, directions, &2))
    open = for {_, %{opened: door}} <- moves, door != nil, into: turn.open, do: door

    knowledge = Knowledge.observe(turn.knowledge, constants, board, open, characters, {state.turn, number})

    {shots, random} = shoot(constants, board, open, characters, moves, turn.random)
    knowledge = Knowledge.hear(knowledge, constants, board, open, characters, shots, {state.turn, number})
    breaks = Enum.filter(shots, & &1.broke)
    knowledge = Knowledge.see_breaks(knowledge, constants, board, open, characters, breaks)
    actions = Map.new(orders, fn {id, _} -> {id, action(moves[id], characters[id])} end)
    {characters, deaths} = damage(constants, characters, shots)
    knowledge = Knowledge.witness(knowledge, characters, deaths)

    record = %{
      step: number,
      characters: characters,
      actions: actions,
      moves: moves,
      open: open,
      shots: shots,
      deaths: deaths,
      knowledge: knowledge
    }

    turn = %{
      characters: end_step(constants, characters, shots),
      orders: Map.new(orders, fn {id, order} -> {id, %{order | way: way_left(order.way, moves[id])}} end),
      open: for(%{broke: pane} <- breaks, into: open, do: pane),
      random: random,
      knowledge: knowledge
    }

    {record, turn}
  end

  # Whoever sets out takes a cone down. Whoever aims turns to the target.
  defp begin_step(constants, {id, order}, characters) do
    character = Map.fetch!(characters, id)

    character =
      case order do
        %{way: [_ | _]} -> %{character | cone: nil}
        %{way: []} -> constants |> take_aim(character, order) |> face_target()
      end

    %{characters | id => character}
  end

  # There is no way to point at the tile on which one stands, which is where somebody can be
  # who was stopped.
  defp take_aim(_constants, %{health: 0} = character, _order), do: character
  defp take_aim(_constants, character, %{aim: nil}), do: character
  defp take_aim(_constants, %{tile: tile} = character, %{aim: tile}), do: %{character | cone: nil}

  defp take_aim(constants, character, %{aim: target}) do
    %{character | cone: %{target: target, arming: constants.guns[character.gun].arm}}
  end

  defp face_target(%{cone: nil} = character), do: character
  defp face_target(character), do: %{character | facing: Board.direction(character.tile, character.cone.target)}

  # Who got nowhere keeps facing as before.
  defp put_move({_id, %{stopped: true}}, _directions, characters), do: characters

  defp put_move({id, %{path: path}}, directions, characters) do
    character = Map.fetch!(characters, id)
    %{characters | id => %{character | tile: List.last(path, character.tile), facing: directions[id]}}
  end

  # Whoever is stopped goes no further. A door that was opened is still to be walked through.
  defp way_left([], _move), do: []
  defp way_left(_way, %{stopped: true}), do: []
  defp way_left(way, %{path: []}), do: way
  defp way_left([_ | way], _move), do: way

  # One after the other by number, because that is the order of the rolls. They all count as
  # fired at the same time: nobody is hurt and no pane is broken before all have fired.
  defp shoot(constants, board, open, characters, moves, random) do
    living = characters |> State.living() |> Enum.sort_by(& &1.id)

    Enum.flat_map_reduce(living, random, fn shooter, random ->
      gun = constants.guns[shooter.gun]

      case target(constants, board, open, gun, shooter, living) do
        nil ->
          {[], random}

        target ->
          moved = match?(%{path: [_]}, moves[target.id])
          {shot, random} = fire(constants, board, open, gun, {shooter, target, moved}, random)
          {[Map.merge(shot, %{shooter: shooter.id, gun: gun.id, from: shooter.tile})], random}
      end
    end)
  end

  defp fire(constants, board, open, gun, {shooter, target, moved}, random) do
    case Board.pane(board, open, shooter.tile, target.tile) do
      nil ->
        {roll, random} = :rand.uniform_s(100, random)
        pct = Rules.hit_chance(constants, board, gun, shooter.tile, target.tile, moved)
        {%{to: target.tile, target: target.id, pct: pct, hit: roll <= pct, broke: nil}, random}

      # It hits nobody for certain, so there is nothing to roll.
      pane ->
        {%{to: pane, target: nil, pct: 0, hit: false, broke: pane}, random}
    end
  end

  defp target(constants, board, open, gun, %{cone: %{arming: 0, target: aim}, reload: 0} = shooter, living) do
    %{side: side, tile: from} = shooter

    living
    |> Enum.filter(&(&1.side != side and Rules.in_cone?(constants, board, open, gun, from, aim, &1.tile)))
    |> Enum.min_by(&{Board.distance_squared(from, &1.tile), &1.id}, fn -> nil end)
  end

  defp target(_constants, _board, _doors, _gun, _shooter, _living), do: nil

  defp damage(constants, characters, shots) do
    hits = shots |> Enum.filter(& &1.hit) |> Enum.group_by(& &1.target, &constants.guns[&1.gun].damage)

    Enum.reduce(Enum.sort(hits), {characters, []}, fn {id, damages}, {characters, deaths} ->
      character = characters[id]
      health = max(character.health - Enum.sum(damages), 0)

      if health == 0,
        do: {%{characters | id => %{character | health: 0, cone: nil}}, deaths ++ [id]},
        else: {%{characters | id => %{character | health: health}}, deaths}
    end)
  end

  defp action(%{opened: door}, _character) when door != nil, do: "open"
  defp action(%{}, _character), do: "move"
  defp action(nil, %{cone: nil}), do: "idle"
  defp action(nil, %{cone: %{arming: 0}}), do: "armed"
  defp action(nil, _character), do: "arm"

  # Every cone that is up arms for a step more, and every gun gets a step closer to its next shot.
  defp end_step(constants, characters, shots) do
    fired = MapSet.new(shots, & &1.shooter)

    Map.new(characters, fn {id, character} ->
      reload = if id in fired, do: constants.guns[character.gun].cycle, else: character.reload
      cone = character.cone && %{character.cone | arming: max(character.cone.arming - 1, 0)}
      {id, %{character | reload: max(reload - 1, 0), cone: cone}}
    end)
  end
end
