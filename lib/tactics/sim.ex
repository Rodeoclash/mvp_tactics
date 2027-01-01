defmodule Tactics.Sim do
  @moduledoc """
  The rules of the game, as pure functions: state in, state out.

  A match is a state from `new/4`. Each turn, `plan/3` turns what a player ordered into a
  plan, `hostile_plan/3` makes one for each hostile, and `resolve/2` plays all of them at
  once. `view/2` and `trace_view/3` make what a squad may see of it.

  A state, a trace, a map, and a hostile's memory hold hidden information and are opaque.
  Only what `view/2`, `trace_view/3`, and `plan/3` return may be sent to a client, and only
  to the squad it was made for. All of that is plain data that encodes to JSON, with tiles
  as `[x, y]`, counted from the top left from 0.

  The same constants, map, seed, and plans always give the same states.
  """

  use Boundary

  alias Tactics.Sim.Board
  alias Tactics.Sim.Hostile
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.MapFile
  alias Tactics.Sim.Plan
  alias Tactics.Sim.Planner
  alias Tactics.Sim.Resolver
  alias Tactics.Sim.State
  alias Tactics.Sim.View

  @typedoc "Opaque"
  @type game_map :: Board.t()

  @typedoc "Opaque"
  @type state :: State.t()

  @typedoc "Opaque. What happened in each step of a turn, for `trace_view/3`"
  @type trace :: [Resolver.step()]

  @typedoc "Opaque"
  @type memory :: Hostile.memory() | nil

  @type char_id :: pos_integer
  @type squad :: :a | :b
  @type side :: squad | :hostile
  @type kind :: :player | :sentry | :patrol | :hunter
  @type roster :: [%{id: char_id, side: side, kind: kind}]

  @typedoc "`[x, y]`"
  @type tile :: [non_neg_integer]

  @typedoc "`[dx, dy]`, each of -1, 0, and 1, and never both 0"
  @type direction :: [-1..1]

  @typedoc ~S(`"narrow"`, `"medium"` or `"wide"`)
  @type width :: String.t()

  @typedoc """
  Decoded JSON: `%{"hold" => boolean, "orders" => [order]}`. An order is one of

    * `["go", tile]`. Its first steps with two more tiles of the way ahead cover both, for a
      banked point each, until the bank is empty
    * `["wait"]`, one step
    * `["face", tile]`, turns to the nearest of the 8 directions
    * `["overwatch", tile, width]`
    * `["shot", tile]`

  A cone is held, and paid for, only if the first step is a wait. Otherwise `"hold"` counts
  as `false`.
  """
  @type draft :: %{String.t() => boolean | [[String.t() | tile]]}

  @typedoc """
  `%{"hold" => boolean, "steps" => [step]}` with one entry for each step of the turn. It is
  the same after a round trip through JSON. Callers have no need to look inside.
  """
  @type plan :: Plan.t()

  @type action :: %{
          # "move", "open", "sprint", "wait", "face", "overwatch" or "shot". A sprint is a move
          # of two tiles
          action: String.t(),
          # Of a cone, a shot, or a turn
          target: tile | nil,
          width: width | nil
        }

  @typedoc "`[x, y, percent]`"
  @type chance :: [non_neg_integer]

  @type preview :: %{
          # As the turn begins: `points` are those left after the upkeep
          start: %{tile: tile, facing: direction, points: non_neg_integer, bank: non_neg_integer},
          upkeep: non_neg_integer,
          steps: [
            %{
              step: pos_integer,
              action: String.t(),
              target: tile | nil,
              width: width | nil,
              # Index of the order it belongs to, or nil for the waits that fill up the turn
              order: non_neg_integer | nil,
              # These four are after the step
              tile: tile,
              facing: direction,
              points: non_neg_integer,
              bank: non_neg_integer,
              # The tiles entered: none, one, or two
              path: [tile],
              # Of a shot, at somebody who stands still
              hit_pct: 0..100 | nil
            }
          ],
          # One for each order. A walk is not complete if steps or points ran out on the way
          orders: [%{steps: non_neg_integer, complete: boolean}],
          # What carries over to the next turn
          banks: non_neg_integer,
          cones: [
            %{
              target: tile,
              width: width,
              # One more than a turn has steps if it is armed only for the next turn
              from_step: pos_integer,
              # nil if it is still up when the turn ends
              to_step: pos_integer | nil,
              tiles: [tile]
            }
          ],
          # Where the orders end, what the character would see from there, and the chance to hit
          # somebody who stands still
          end: %{tile: tile, facing: direction, sees: [tile], chances: [chance]}
        }

  @type plan_error ::
          :no_such_character
          | :dead
          | :invalid_draft
          | :no_cone
          | :not_enough_points
          | :no_steps_left
          | :outside_map
          | :not_walkable
          | :no_path
          | :own_tile
          | :out_of_range
          | :out_of_arc

  @type cone_view :: %{target: tile, width: width, tiles: [tile]}
  @typedoc "As it was seen last"
  @type ghost :: %{id: char_id, side: side, tile: tile, facing: direction, turn: non_neg_integer}
  @type body :: %{id: char_id, side: side, tile: tile}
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
              tile: tile,
              facing: direction,
              health: non_neg_integer,
              alive: boolean,
              bank: non_neg_integer,
              cone: cone_view | nil
            }
          ],
          enemies: [%{id: char_id, side: side, tile: tile, facing: direction, health: pos_integer}],
          ghosts: [ghost],
          trails: [%{id: char_id, side: side, pieces: [[tile]]}],
          bodies: [body],
          doors: [door],
          visible: [tile]
        }

  @type step_view :: %{
          step: pos_integer,
          own: [
            %{
              id: char_id,
              tile: tile,
              facing: direction,
              health: non_neg_integer,
              alive: boolean,
              points: non_neg_integer,
              bank: non_neg_integer,
              cone: cone_view | nil,
              did: action,
              path: [tile],
              stopped: boolean
            }
          ],
          # `from` is the tile of the step before, or nil if it was not in sight then
          enemies: [
            %{
              id: char_id,
              side: side,
              tile: tile,
              facing: direction,
              health: non_neg_integer,
              from: tile | nil
            }
          ],
          shots: [
            %{
              from: tile | nil,
              shooter: char_id | nil,
              to: tile | nil,
              target: char_id | nil,
              hit: boolean | nil,
              pct: 0..100 | nil
            }
          ],
          deaths: [body],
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

  @doc """
  Starts a match. Start tiles and posts are dealt in the order of the roster.

  `constants` is the keyword list under `config :tactics, Tactics.Sim, :constants`, with
  exactly those keys. Players belong to a squad, and the other kinds to `:hostile`.
  """
  @spec new(constants :: keyword(non_neg_integer), game_map, seed :: integer, roster) ::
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

  @doc "A plan to wait all turn, holding a cone that is up if it can be paid for."
  @spec empty_plan(state, char_id) :: plan
  def empty_plan(%State{} = state, char_id) do
    Plan.empty(state.constants, Map.fetch!(state.characters, char_id))
  end

  @doc """
  The plan of a hostile, from what it sees itself and its memory. The memory is `nil` at
  first, and has to be passed back in for the next turn. Call it once a turn.
  """
  @spec hostile_plan(state, char_id, memory) :: {plan, memory}
  def hostile_plan(%State{} = state, char_id, memory) do
    case Map.fetch!(state.characters, char_id) do
      %{health: 0} -> {empty_plan(state, char_id), memory}
      %{side: :hostile} -> state |> Knowledge.percept(char_id) |> Hostile.plan(memory)
    end
  end

  @doc """
  Plays a turn. Whoever has no plan gets the one of `empty_plan/2`, and plans of the dead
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
