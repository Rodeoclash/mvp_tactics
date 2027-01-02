defmodule Tactics.Matches.Match do
  @moduledoc false
  # A row of the table, and the three shapes it is turned into: the record, the summary for a
  # list, and the demo, which is the record as a JSON file.

  use Ecto.Schema

  # The version of the shape of a demo, and of `constants`, `roster`, and `turns`. Count it up
  # when that changes.
  @format 4

  # In the order of the file, so that whoever opens one sees first what it is.
  @demo_fields [:format, :build, :map, :seed, :outcome, :constants, :roster, :turns]

  @type t :: %__MODULE__{}

  schema "matches" do
    field :format, :integer
    field :build, :string
    field :map, :string
    field :seed, :integer
    # "draw", or the side that won
    field :outcome, :string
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
      outcome: outcome_name(outcome),
      constants: Map.new(constants),
      roster: roster,
      turns: turns
    }
  end

  defp outcome_name(:draw), do: "draw"
  defp outcome_name({:won, side}), do: Atom.to_string(side)

  # The atoms come from rows that only this module writes, and from demos that a developer
  # reads in. A constant or a kind may have been removed from the rules since, and dev loads a
  # module only when it is first called, so an atom need not exist.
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
          %{id: id, side: String.to_atom(side), kind: String.to_atom(kind), gun: entry["gun"]}
        end),
      turns:
        Enum.map(turns, fn %{"plans" => plans, "hash" => hash} ->
          %{plans: Map.new(plans, fn {id, plan} -> {String.to_integer(id), plan} end), hash: hash}
        end)
    }
  end

  @doc "`row` has the fields of a match but `turns`, which is how many there are. Each of `squads` is counted."
  @spec to_summary(map, squads :: [atom]) :: map
  def to_summary(row, squads) do
    %{roster: roster, outcome: outcome, inserted_at: ended_at, format: format} = row
    sizes = Enum.frequencies_by(roster, & &1["side"])

    row
    |> Map.take([:id, :format, :build, :map, :turns])
    |> Map.merge(%{
      ended_at: ended_at,
      replays: format == @format,
      squads: Map.new(squads, &{&1, Map.get(sizes, Atom.to_string(&1), 0)}),
      hostiles: Map.get(sizes, "hostile", 0),
      outcome: record_outcome(outcome)
    })
  end

  # Of a row, like the other atoms.
  # sobelow_skip ["DOS.StringToAtom"]
  defp record_outcome("draw"), do: :draw
  defp record_outcome(side), do: {:won, String.to_atom(side)}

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
