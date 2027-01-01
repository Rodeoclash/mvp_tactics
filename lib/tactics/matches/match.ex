defmodule Tactics.Matches.Match do
  @moduledoc false
  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "matches" do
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
    %{map: map, seed: seed, outcome: outcome, constants: constants, roster: roster, turns: turns} = record

    %__MODULE__{
      map: map,
      seed: seed,
      outcome: with({:won, side} <- outcome, do: side),
      constants: Map.new(constants),
      roster: roster,
      turns: turns
    }
  end

  # The atoms come from rows that only this module writes. A constant may have been removed
  # from the rules since, so its atom need not exist.
  @spec to_record(t) :: map
  # sobelow_skip ["DOS.StringToAtom"]
  def to_record(%__MODULE__{} = match) do
    %{map: map, seed: seed, outcome: outcome, constants: constants, roster: roster, turns: turns} = match

    %{
      map: map,
      seed: seed,
      outcome: if(outcome == :draw, do: :draw, else: {:won, outcome}),
      constants: constants |> Enum.sort() |> Enum.map(fn {key, value} -> {String.to_atom(key), value} end),
      roster:
        Enum.map(roster, fn %{"id" => id, "side" => side, "kind" => kind} ->
          %{id: id, side: String.to_existing_atom(side), kind: String.to_existing_atom(kind)}
        end),
      turns:
        Enum.map(turns, fn %{"plans" => plans, "hash" => hash} ->
          %{plans: Map.new(plans, fn {id, plan} -> {String.to_integer(id), plan} end), hash: hash}
        end)
    }
  end
end
