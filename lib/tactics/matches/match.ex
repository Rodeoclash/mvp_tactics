defmodule Tactics.Matches.Match do
  @moduledoc false
  # A row of the table, and the three shapes it is turned into: the record, the summary for a
  # list, and the demo, which is the record as a JSON file.

  use Ecto.Schema

  # The version of the shape of a demo, and of `constants`, `roster`, and `turns`. Count it up
  # when that changes.
  @format 3

  # In the order of the file, so that whoever opens one sees first what it is.
  @demo_fields [:format, :build, :map, :seed, :outcome, :constants, :roster, :turns]

  # By name. Dev loads a module only when it is first called, so the atoms of the rules need
  # not exist yet when a demo is read.
  @sides Map.new([:a, :b, :hostile], &{Atom.to_string(&1), &1})
  @kinds Map.new([:player, :bot, :sentry, :patrol, :hunter], &{Atom.to_string(&1), &1})

  @type t :: %__MODULE__{}

  schema "matches" do
    field :format, :integer
    field :build, :string
    field :map, :string
    field :seed, :integer
    field :outcome, Ecto.Enum, values: [:draw, :a, :b, :hostile]
    field :constants, :map
    field :roster, {:array, :map}
    # Each is `%{"plans" => %{"<character id>" => plan}, "hash" => hash}`
    field :turns, {:array, :map}

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @spec from_record(map) :: t
  def from_record(record) do
    %{build: build, map: map, seed: seed, outcome: outcome, constants: constants, roster: roster, turns: turns} = record

    %__MODULE__{
      format: @format,
      build: build,
      map: map,
      seed: seed,
      outcome: with({:won, side} <- outcome, do: side),
      constants: Map.new(constants),
      roster: roster,
      turns: turns
    }
  end

  # The atoms come from rows that only this module writes, and from demos that a developer
  # reads in. A constant may have been removed from the rules since, so its atom need not exist.
  @spec to_record(t) :: map
  # sobelow_skip ["DOS.StringToAtom"]
  def to_record(%__MODULE__{} = match) do
    %{build: build, map: map, seed: seed, outcome: outcome, constants: constants, roster: roster, turns: turns} = match

    %{
      build: build,
      map: map,
      seed: seed,
      outcome: record_outcome(outcome),
      constants: constants |> Enum.sort() |> Enum.map(fn {key, value} -> {String.to_atom(key), value} end),
      roster:
        Enum.map(roster, fn %{"id" => id, "side" => side, "kind" => kind} = entry ->
          # There were no guns in format 1.
          %{id: id, side: Map.fetch!(@sides, side), kind: Map.fetch!(@kinds, kind), gun: entry["gun"]}
        end),
      turns:
        Enum.map(turns, fn %{"plans" => plans, "hash" => hash} ->
          %{plans: Map.new(plans, fn {id, plan} -> {String.to_integer(id), plan} end), hash: hash}
        end)
    }
  end

  @doc "`row` has the fields of a match but `turns`, which is how many there are."
  @spec to_summary(map) :: map
  def to_summary(row) do
    %{roster: roster, outcome: outcome, inserted_at: ended_at, format: format} = row
    sizes = Enum.frequencies_by(roster, & &1["side"])

    row
    |> Map.take([:id, :format, :build, :map, :turns])
    |> Map.merge(%{
      ended_at: ended_at,
      replays: format == @format,
      squads: %{a: Map.get(sizes, "a", 0), b: Map.get(sizes, "b", 0)},
      hostiles: Map.get(sizes, "hostile", 0),
      outcome: record_outcome(outcome)
    })
  end

  defp record_outcome(:draw), do: :draw
  defp record_outcome(side), do: {:won, side}

  @spec to_demo(t) :: json :: String.t()
  def to_demo(%__MODULE__{} = match) do
    dumped = Ecto.embedded_dump(match, :json)
    @demo_fields |> Enum.map(&{&1, Map.fetch!(dumped, &1)}) |> Jason.OrderedObject.new() |> Jason.encode!()
  end

  @spec from_demo!(json :: String.t()) :: t
  def from_demo!(json) do
    case Jason.decode!(json) do
      %{"format" => @format} = demo -> Ecto.embedded_load(__MODULE__, demo, :json)
      _ -> raise ArgumentError, "not a demo of format #{@format}"
    end
  end
end
