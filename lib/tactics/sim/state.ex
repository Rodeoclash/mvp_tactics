defmodule Tactics.Sim.State do
  @moduledoc false

  alias Tactics.Sim.Board
  alias Tactics.Sim.Knowledge
  alias Tactics.Sim.Rules

  @enforce_keys [:constants, :board, :turn, :characters, :open, :random, :knowledge]
  defstruct @enforce_keys

  @type id :: pos_integer
  # A squad, by its name in the starts of the board, or `:hostile`
  @type side :: atom
  @type character :: %{
          id: id,
          side: side,
          kind: :player | :bot | :patrol | :hunter,
          tile: Board.tile(),
          facing: Board.direction(),
          health: non_neg_integer,
          gun: Rules.gun_id(),
          # Steps until the gun can fire again
          reload: non_neg_integer,
          # `arming` is how many steps it still takes to come up
          cone: %{target: Board.tile(), arming: non_neg_integer} | nil,
          post: Board.post() | nil
        }

  @type t :: %__MODULE__{
          constants: Rules.constants(),
          board: Board.t(),
          # The turn that is being planned, from 1
          turn: pos_integer,
          characters: %{id => character},
          # Doors that are open, and panes that are broken
          open: Board.open(),
          # As exported by :rand, which is plain data
          random: :rand.export_state(),
          knowledge: Knowledge.t()
        }

  @spec new(keyword, Board.t(), integer, [map]) :: {:ok, t} | {:error, term}
  def new(constants, board, seed, roster) do
    with {:ok, constants} <- Rules.constants(constants),
         :ok <- check_roster(roster, board, constants.guns),
         {:ok, characters} <- place(roster, board, constants) do
      open = MapSet.new()

      {:ok,
       %__MODULE__{
         constants: constants,
         board: board,
         turn: 1,
         characters: characters,
         open: open,
         random: :exsss |> :rand.seed_s(seed) |> :rand.export_seed_s(),
         knowledge: Knowledge.new(constants, board, open, characters)
       }}
    end
  end

  defp check_roster([_ | _] = roster, board, guns) do
    ids = Enum.map(roster, & &1[:id])

    if Enum.all?(roster, &valid_entry?(&1, board, guns)) and ids == Enum.uniq(ids),
      do: :ok,
      else: {:error, :invalid_roster}
  end

  defp check_roster(_, _board, _guns), do: {:error, :invalid_roster}

  defp valid_entry?(%{id: id, side: side, kind: kind, gun: gun}, board, guns) when is_integer(id) and id > 0 do
    is_map_key(guns, gun) and
      ((is_map_key(board.starts, side) and kind in [:player, :bot]) or (side == :hostile and kind in [:patrol, :hunter]))
  end

  defp valid_entry?(_, _board, _guns), do: false

  defp place(roster, board, constants) do
    places = Map.put(board.starts, :hostile, board.posts)

    roster
    |> Enum.reduce_while({:ok, %{}, places}, fn entry, {:ok, characters, places} ->
      case places[entry.side] do
        [] ->
          {:halt, {:error, :too_many_characters}}

        [place | rest] ->
          character =
            Map.merge(Map.take(entry, [:id, :side, :kind, :gun]), %{
              tile: place.tile,
              facing: place.facing,
              health: constants.health,
              reload: 0,
              cone: nil,
              post: if(entry.side == :hostile, do: place)
            })

          {:cont, {:ok, Map.put(characters, entry.id, character), %{places | entry.side => rest}}}
      end
    end)
    |> case do
      {:ok, characters, _} -> {:ok, characters}
      error -> error
    end
  end

  def living(characters), do: for({_, character} <- characters, character.health > 0, do: character)

  @spec outcome(t) :: :running | {:won, side} | :draw
  def outcome(state) do
    case state.characters |> living() |> Enum.map(& &1.side) |> Enum.uniq() do
      [] -> :draw
      [side] -> {:won, side}
      _ -> :running
    end
  end

  @spec hash(t) :: String.t()
  def hash(state) do
    state
    |> Map.from_struct()
    |> Map.put(:board, state.board.digest)
    |> canonical()
    |> :erlang.term_to_binary(minor_version: 2)
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  # Maps and sets have no order that can be relied on, so they become sorted lists.
  defp canonical(%MapSet{} = set), do: [:set | Enum.sort(set)]
  defp canonical(map) when is_map(map), do: [:map | map |> Enum.sort() |> Enum.map(fn {k, v} -> {k, canonical(v)} end)]
  defp canonical(list) when is_list(list) and is_map(hd(list)), do: Enum.map(list, &canonical/1)
  defp canonical(term), do: term
end
