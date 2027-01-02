defmodule Tactics.Sim do
  @moduledoc """
  The rules of the game, as pure functions: state in, state out.

  A match is a state from `new/4`. Each turn, `plan/3` turns what a player ordered into a
  plan, `hostile_plan/3` makes one for each hostile and `bot_plans/2` those of the bots, and
  `resolve/2` plays all of them at once. `view/2` and `trace_view/3` make what a squad may see
  of it.

  A state, a trace, a map, and a memory hold hidden information and are opaque. Only what
  `view/2` and `trace_view/3` return, and the previews of `plan/3` and `bot_plans/2`, may be
  sent to a client, and only to the squad it was made for. All of that is plain data that
  encodes to JSON, with tiles as `[x, y]`, counted from the top left from 0.

  The same constants, map, seed, and plans always give the same states.
  """

  use Boundary

  alias Tactics.Sim.Board
  alias Tactics.Sim.Bot
  alias Tactics.Sim.Hostile
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.MapFile
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Resolver
  alias Tactics.Sim.Rules
  alias Tactics.Sim.State
  alias Tactics.Sim.View

  @typedoc "Opaque"
  @type game_map :: Board.t()

  @typedoc "Opaque"
  @type state :: State.t()

  @typedoc "Opaque. What happened in each step of a turn, for `trace_view/3`"
  @type trace :: [Resolver.step()]

  @typedoc "Opaque. Of a hostile or a bot"
  @type memory :: Hostile.memory() | Bot.memory() | nil

  @type char_id :: pos_integer
  @type squad :: :a | :b
  @type side :: squad | :hostile
  @type kind :: :player | :bot | :sentry | :patrol | :hunter
  @type roster :: [%{id: char_id, side: side, kind: kind, gun: gun_id}]

  @typedoc "`[x, y]`"
  @type tile :: [non_neg_integer]

  @typedoc "`[dx, dy]`, each of -1, 0, and 1, and never both 0"
  @type direction :: [-1..1]

  @typedoc "The `id` of one of the guns in the constants"
  @type gun_id :: String.t()

  @typedoc """
  The keyword list under `config :tactics, Tactics.Sim, :constants`: numbers, the ids of guns,
  and under `:guns` a list of maps with string keys. All of it is the same after a round trip
  through JSON, but for the names of the constants.
  """
  @type constants :: keyword(non_neg_integer | gun_id | [map])

  @type gun :: %{
          id: gun_id,
          name: String.t(),
          # "narrow", "medium" or "wide"
          cone: String.t(),
          range: pos_integer,
          arm: pos_integer,
          cycle: pos_integer,
          damage: non_neg_integer,
          # How many tiles away a shot is heard
          loud: non_neg_integer
        }

  @typedoc """
  Decoded JSON: `%{"move" => tile | nil, "aim" => tile | nil}`. The character moves to the one
  and then aims at the other. A move without an aim aims ahead, the way that the character
  walked last. With neither, a cone that is up stays up. A move that is too long is cut short,
  and one to where the character stands is none.
  """
  @type draft :: %{String.t() => tile | nil}

  @typedoc """
  `%{"move" => [direction], "aim" => tile | nil}`, with a direction for each tile of the way. It
  is the same after a round trip through JSON. Callers have no need to look inside.
  """
  @type plan :: Plan.t()

  @typedoc ~S"""
  What a character does in a step: `"move"`, `"open"` (a door), `"arm"` (the cone is coming
  up), `"armed"`, or `"idle"`
  """
  @type action :: String.t()

  @typedoc "`[x, y, percent]`"
  @type chance :: [non_neg_integer]

  @type preview :: %{
          start: %{tile: tile, facing: direction},
          gun: gun,
          move:
            %{
              # The tiles entered, in order
              path: [tile],
              # With those that go into opening doors
              steps: pos_integer,
              # false if it was cut short
              complete: boolean
            }
            | nil,
          # One for every step of the turn, as it is after the step
          steps: [%{step: pos_integer, action: action, tile: tile, facing: direction}],
          cone:
            %{
              target: tile,
              # From where the plan leaves the character
              tiles: [tile],
              # The first step in which it is armed. More than a turn has steps if that is only in
              # a later turn
              from_step: pos_integer,
              # Whether it is the one that was up before
              kept: boolean,
              # Whether the draft has a move without an aim
              ahead: boolean
            }
            | nil,
          # How often the cone could fire in this turn at most
          shots: non_neg_integer,
          # Where the turn ends, what the character would see from there, and the chance to hit
          # somebody who stands still in the cone
          end: %{tile: tile, facing: direction, sees: [tile], chances: [chance]}
        }

  @type plan_error ::
          :no_such_character
          | :dead
          | :invalid_draft
          | :outside_map
          | :not_walkable
          | :no_path
          | :own_tile
          | :out_of_range

  @typedoc """
  `armed` is whether it can fire: of a view from the first step of the turn on, and of a step
  view in that step. `progress` is how far it has armed, from 0 to 1: of a view as the turn
  begins, and of a step view as the step ends
  """
  @type cone_view :: %{target: tile, tiles: [tile], armed: boolean, progress: float}
  @typedoc "As it was seen last"
  @type ghost :: %{
          id: char_id,
          kind: kind,
          side: side,
          tile: tile,
          facing: direction,
          gun: gun_id,
          turn: non_neg_integer
        }
  @type body :: %{id: char_id, kind: kind, side: side, tile: tile}
  @type door :: %{tile: tile, open: boolean}

  @type map_view :: %{
          width: pos_integer,
          height: pos_integer,
          # The rows of each level, the lowest first
          levels: [[String.t()]],
          palette: %{(char :: String.t()) => %{terrain: type_id, object: type_id | nil}},
          types: %{
            type_id => %{
              # In quarters of a level
              height: non_neg_integer,
              # `#rrggbb`
              colour: String.t(),
              walk: boolean,
              see: boolean,
              cover: boolean
            }
          }
        }
  @type type_id :: String.t()

  @type view :: %{
          turn: pos_integer,
          side: squad,
          map: map_view,
          own: [
            %{
              id: char_id,
              kind: kind,
              tile: tile,
              facing: direction,
              health: non_neg_integer,
              alive: boolean,
              gun: gun_id,
              cone: cone_view | nil
            }
          ],
          enemies: [
            %{
              id: char_id,
              kind: kind,
              side: side,
              tile: tile,
              facing: direction,
              health: pos_integer,
              gun: gun_id
            }
          ],
          ghosts: [ghost],
          trails: [%{id: char_id, side: side, pieces: [[tile]]}],
          bodies: [body],
          # Shots of the turn before whose shooter the squad did not see in that step
          heard: [%{tile: tile, step: pos_integer}],
          doors: [door],
          visible: [tile]
        }

  @type step_view :: %{
          step: pos_integer,
          own: [
            %{
              id: char_id,
              kind: kind,
              tile: tile,
              facing: direction,
              health: non_neg_integer,
              alive: boolean,
              gun: gun_id,
              cone: cone_view | nil,
              did: action,
              # The tile entered, or none
              path: [tile],
              stopped: boolean
            }
          ],
          # `from` is the tile of the step before, or nil if it was not in sight then
          enemies: [
            %{
              id: char_id,
              kind: kind,
              side: side,
              tile: tile,
              facing: direction,
              health: non_neg_integer,
              gun: gun_id,
              from: tile | nil
            }
          ],
          shots: [
            %{
              from: tile | nil,
              shooter: char_id | nil,
              # As little known as the shooter
              gun: gun_id | nil,
              to: tile | nil,
              target: char_id | nil,
              hit: boolean | nil,
              pct: 0..100 | nil
            }
          ],
          # Shots whose shooter the squad did not see
          heard: [%{tile: tile}],
          deaths: [%{id: char_id, side: side, tile: tile}],
          ghosts: [ghost],
          bodies: [body],
          doors: [door],
          visible: [tile]
        }

  @doc """
  Reads a map file and the file of the types that its palette names. Both are JSON. See
  `priv/maps/` and `priv/types.json`.
  """
  @spec load_map(map_json :: binary, types_json :: binary) ::
          {:ok, game_map}
          | {:error,
             :invalid_json
             | :invalid_types
             | :invalid_map
             | :invalid_palette
             | :invalid_levels
             | :unknown_tile
             | :invalid_starts
             | :invalid_posts
             | :too_few_posts
             | :tile_used_twice}
  def load_map(map_json, types_json) when is_binary(map_json) and is_binary(types_json) do
    MapFile.load(map_json, types_json)
  end

  @doc "The guns that there are, in the order of the constants."
  @spec guns(constants) :: [gun]
  def guns(constants) when is_list(constants) do
    for gun <- Keyword.fetch!(constants, :guns), do: gun |> Rules.gun() |> Rules.describe_gun()
  end

  @doc "What somebody carries who did not pick: a player, a bot, or a kind of hostile."
  @spec default_gun(constants, kind) :: gun_id
  def default_gun(constants, :player), do: Keyword.fetch!(constants, :default_gun)
  def default_gun(constants, :bot), do: Keyword.fetch!(constants, :bot_gun)
  def default_gun(constants, :sentry), do: Keyword.fetch!(constants, :sentry_gun)
  def default_gun(constants, :patrol), do: Keyword.fetch!(constants, :patrol_gun)
  def default_gun(constants, :hunter), do: Keyword.fetch!(constants, :hunter_gun)

  @doc """
  Starts a match. Start tiles and posts are dealt in the order of the roster.

  `constants` is the keyword list under `config :tactics, Tactics.Sim, :constants`, with
  exactly those keys. `guns/1` and `default_gun/2` read them for the roster. Players and bots
  belong to a squad, and the other kinds to `:hostile`.
  """
  @spec new(constants, game_map, seed :: integer, roster) ::
          {:ok, state}
          | {:error,
             {:missing_constants, [atom]}
             | {:unknown_constants, [atom]}
             | {:invalid_constant, atom}
             | :invalid_roster
             | :too_many_characters}
  def new(constants, %Board{} = map, seed, roster) when is_list(constants) and is_integer(seed) do
    State.new(constants, map, seed, roster)
  end

  @doc """
  Works out the plan for a draft, and what to show of it, from what the character's side
  knows. A draft that breaks a rule is refused whole.
  """
  @spec plan(state, char_id, draft) :: {:ok, %{plan: plan, preview: preview}} | {:error, plan_error}
  def plan(%State{} = state, char_id, draft) do
    case state.characters do
      %{^char_id => %{health: 0}} ->
        {:error, :dead}

      %{^char_id => _} ->
        percept = Knowledge.percept(state, char_id)

        with {:ok, run} <- Planner.compile(percept, draft) do
          {:ok, %{plan: run.plan, preview: Planner.preview(percept, run)}}
        end

      _ ->
        {:error, :no_such_character}
    end
  end

  @doc "A plan without a move and an aim. A cone that is up stays up, and goes on arming."
  @spec empty_plan() :: plan
  def empty_plan, do: Plan.empty()

  @doc """
  The plan of a hostile, from what it sees and hears itself and its memory. The memory is `nil`
  at first, and has to be passed back in for the next turn. Call it once a turn.
  """
  @spec hostile_plan(state, char_id, memory) :: {plan, memory}
  def hostile_plan(%State{} = state, char_id, memory) do
    case Map.fetch!(state.characters, char_id) do
      %{health: 0} -> {empty_plan(), memory}
      %{side: :hostile} -> state |> Knowledge.percept(char_id) |> Hostile.plan(memory)
    end
  end

  @doc """
  The plans of all living bots, each from what its squad knows and its memory. `memories` has
  the one of each bot from the turn before, and may have others. Call it once a turn.
  """
  @spec bot_plans(state, memories :: %{char_id => memory}) ::
          %{char_id => %{plan: plan, preview: preview, memory: memory}}
  def bot_plans(%State{} = state, memories) when is_map(memories) do
    bots = for {id, %{kind: :bot, health: health}} when health > 0 <- Enum.sort(state.characters), do: id

    {planned, _} =
      Enum.map_reduce(bots, [], fn id, ends ->
        side = state.characters[id].side
        percept = Knowledge.percept(state, id)

        # Bots of a squad know where those before them are going, so that they do not stop each other.
        taken = for {^side, tile} <- ends, into: percept.occupied, do: tile
        {run, memory} = Bot.plan(%{percept | occupied: taken}, memories[id])

        {{id, %{plan: run.plan, preview: Planner.preview(percept, run), memory: memory}}, [{side, run.tile} | ends]}
      end)

    Map.new(planned)
  end

  @doc """
  Plays a turn. Whoever has no plan gets the one of `empty_plan/0`, and plans of the dead
  are ignored. Raises an `ArgumentError` for a plan that breaks the rules.
  """
  @spec resolve(state, plans :: %{char_id => plan}) :: %{state: state, trace: trace}
  def resolve(%State{} = state, plans) when is_map(plans), do: Resolver.resolve(state, plans)

  @doc "A hash of the whole state, the random generator and the map included, in hexadecimal."
  @spec hash(state) :: String.t()
  def hash(%State{} = state), do: State.hash(state)

  @doc "Who has won: the only side with anybody alive. A draw if nobody is."
  @spec outcome(state) :: :running | {:won, side} | :draw
  def outcome(%State{} = state), do: State.outcome(state)

  @doc "What a squad is shown while planning."
  @spec view(state, squad) :: view
  def view(%State{} = state, side) when side in [:a, :b], do: View.view(state, side)

  @doc "What a squad is shown of a turn, step by step. `state` is the one the turn began with."
  @spec trace_view(state, trace, squad) :: [step_view]
  def trace_view(%State{} = state, trace, side) when is_list(trace) and side in [:a, :b] do
    View.trace_view(state, trace, side)
  end
end
