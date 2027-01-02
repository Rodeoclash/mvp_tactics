defmodule Tactics.Matches do
  @moduledoc """
  Recorded matches: what it takes to play a match again exactly, and a hash of the state
  after every turn to check that it does.

  A demo is a record as a JSON file, for whoever wants to keep one or play it again elsewhere.
  It plays again exactly only on the build that it names, or on one with the same rules.
  Neither a record nor a demo has the names of players.
  """

  use Boundary, deps: [Tactics.Repo, Tactics.Sim]

  import Ecto.Query, only: [from: 2]

  alias Tactics.Matches.Match
  alias Tactics.Repo
  alias Tactics.Sim

  @type match_id :: pos_integer
  @type outcome :: :draw | {:won, Sim.side()}
  @type turn :: %{plans: %{Sim.char_id() => Sim.plan()}, hash: String.t()}
  @type recorded :: %{
          # The git commit that the match was played on, or "dev"
          build: String.t(),
          constants: Sim.constants(),
          # The name of a file in `priv/maps/`, without its ending
          map: String.t(),
          seed: integer,
          roster: Sim.roster(),
          turns: [turn],
          outcome: outcome
        }
  @type summary :: %{
          id: match_id,
          ended_at: DateTime.t(),
          map: String.t(),
          # How many were played
          turns: non_neg_integer,
          # How many members each squad had, bots included. It has every squad that a room has, with 0
          # for one that was not in the match
          squads: %{Sim.squad() => non_neg_integer},
          hostiles: non_neg_integer,
          outcome: outcome,
          # As in `t:recorded/0`, or "unknown" for a match from before builds were recorded
          build: String.t(),
          # The version of the format of its demo
          format: pos_integer,
          # Whether that is the one of today. An older demo can be downloaded, but not played again
          replays: boolean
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

  @doc "The latest matches, newest first, at most `limit` of them."
  @spec list(limit :: pos_integer) :: [summary]
  def list(limit) when is_integer(limit) do
    query =
      from match in Match,
        order_by: [desc: match.id],
        limit: ^limit,
        select: map(match, [:id, :format, :build, :map, :outcome, :roster, :inserted_at]),
        # The plans of a whole match are a lot to load for a number.
        select_merge: %{turns: fragment("cardinality(?)", match.turns)}

    squads = squads()
    query |> Repo.all() |> Enum.map(&Match.to_summary(&1, squads))
  end

  @doc "The demo of a match, and a name for the file."
  @spec fetch_demo(match_id) :: {:ok, %{file_name: String.t(), json: String.t()}} | {:error, :not_found}
  def fetch_demo(match_id) when is_integer(match_id) do
    case Repo.get(Match, match_id) do
      nil ->
        {:error, :not_found}

      %{map: map, inserted_at: ended_at} = match ->
        file_name = "tactics-#{match_id}-#{map}-#{DateTime.to_date(ended_at)}.json"
        {:ok, %{file_name: file_name, json: Match.to_demo(match)}}
    end
  end

  @doc "Reads a demo back into a record, for `verify/1`. Raises if it is not one, or of another format."
  @spec read_demo!(json :: String.t()) :: recorded
  def read_demo!(json) when is_binary(json), do: json |> Match.from_demo!() |> Match.to_record()

  @doc """
  Plays a record again and compares the hash of every turn. The error has the first turn
  that differs, or whose plans break the rules. That is turn 1 for a record that the rules
  of today cannot start, such as one with other constants.
  """
  @spec verify(recorded) :: :ok | {:error, {:turn, pos_integer}}
  def verify(record) when is_map(record) do
    %{constants: constants, map: map, seed: seed, roster: roster, turns: turns} = record

    case Sim.new(constants, load_map!(map), seed, roster) do
      {:ok, state} -> replay(state, turns, 1)
      {:error, _} -> {:error, {:turn, 1}}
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
  # The name comes from the config, from a row that only this context writes, or from a demo that
  # a developer reads in, never from a client.
  # sobelow_skip ["Traversal.FileModule"]
  def load_map!(name) when is_binary(name) do
    [map, types] =
      for file <- ["maps/#{name}", "types"], do: File.read!(Application.app_dir(:tactics, "priv/#{file}.json"))

    {:ok, map} = Sim.load_map(map, types, squads())
    map
  end

  defp squads, do: :tactics |> Application.fetch_env!(Sim) |> Keyword.fetch!(:squads)
end
