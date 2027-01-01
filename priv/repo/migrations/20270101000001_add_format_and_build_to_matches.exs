defmodule Tactics.Repo.Migrations.AddFormatAndBuildToMatches do
  @moduledoc false
  use Ecto.Migration

  # The defaults are for the matches recorded so far, and for those that the commit before
  # this one still records while this runs. From Postgres 11 on, adding a column with a
  # constant default does not rewrite the table, which is what the check warns of.
  def change do
    alter table(:matches) do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :format, :integer, null: false, default: 1
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :build, :text, null: false, default: "unknown"
    end
  end
end
