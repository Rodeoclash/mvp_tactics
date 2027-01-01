defmodule Tactics.Repo.Migrations.CreateMatches do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:matches) do
      add :map, :text, null: false
      add :seed, :bigint, null: false
      add :outcome, :text, null: false
      add :constants, :map, null: false
      add :roster, {:array, :map}, null: false
      add :turns, {:array, :map}, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end
  end
end
