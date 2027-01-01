defmodule Tactics.Matches do
  @moduledoc """
  Recorded matches: what it takes to play a match again exactly, and a hash of the state
  after every turn to check that it does.
  """

  use Boundary, deps: [Tactics.Repo, Tactics.Sim]

  alias Tactics.Matches.Match
  alias Tactics.Repo
  alias Tactics.Sim

  @type match_id :: pos_integer
  @type outcome :: :draw | {:won, Sim.side()}
  @type turn :: %{plans: %{Sim.char_id() => Sim.plan()}, hash: String.t()}
  @type recorded :: %{
          constants: keyword(non_neg_integer),
          # The name of a file in `priv/maps/`, without its ending
          map: String.t(),
          seed: integer,
          roster: Sim.roster(),
          turns: [turn],
          outcome: outcome
        }

  @doc "Stores a match that has ended."
  @spec record(recorded) :: {:ok, match_id}
  def record(record) when is_map(record) do
    %{id: id} = record |> Match.from_record() |> Repo.insert!()
    {:ok, id}
  end

  @doc "A record as `record/1` took it, with the constants in the order of their names."
  @spec fetch(match_id) :: {:ok, recorded} | {:error, :not_found}
  def fetch(match_id) when is_integer(match_id) do
    case Repo.get(Match, match_id) do
      nil -> {:error, :not_found}
      match -> {:ok, Match.to_record(match)}
    end
  end

  @doc """
  Plays a record again and compares the hash of every turn. The error has the first turn
  that differs, or whose plans break the rules. That is turn 1 for a record that the rules
  of today cannot start, such as one with other constants.
  """
  @spec verify(match_id) :: :ok | {:error, {:turn, pos_integer}} | {:error, :not_found}
  def verify(match_id) when is_integer(match_id) do
    with {:ok, record} <- fetch(match_id) do
      %{constants: constants, map: map, seed: seed, roster: roster, turns: turns} = record

      case Sim.new(constants, load_map!(map), seed, roster) do
        {:ok, state} -> replay(state, turns, 1)
        {:error, _} -> {:error, {:turn, 1}}
      end
    end
  end

  defp replay(_state, [], _number), do: :ok

  defp replay(state, [%{plans: plans, hash: hash} | rest], number) do
    case resolve(state, plans) do
      {:ok, state} ->
        if Sim.hash(state) == hash, do: replay(state, rest, number + 1), else: {:error, {:turn, number}}

      :error ->
        {:error, {:turn, number}}
    end
  end

  # `Sim.resolve/2` raises for plans that break the rules, which a room never lets through.
  defp resolve(state, plans) do
    {:ok, Sim.resolve(state, plans).state}
  rescue
    ArgumentError -> :error
  end

  @doc "The map that a record names. Raises if there is none or if it is not valid."
  @spec load_map!(name :: String.t()) :: Sim.game_map()
  # The name comes from the config or from a row that only this context writes, never from a client.
  # sobelow_skip ["Traversal.FileModule"]
  def load_map!(name) when is_binary(name) do
    [map, types] =
      for file <- ["maps/#{name}", "types"], do: File.read!(Application.app_dir(:tactics, "priv/#{file}.json"))

    {:ok, map} = Sim.load_map(map, types)
    map
  end
end
