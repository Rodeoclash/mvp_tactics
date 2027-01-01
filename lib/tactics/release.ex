defmodule Tactics.Release do
  @moduledoc "Tasks for a release, which has no Mix."

  use Boundary, deps: [Tactics.Repo]

  @doc "Runs every pending migration. Raises if one fails or if the database does not answer."
  # Called by rel/overlays/bin/server, before the server starts.
  @spec migrate() :: :ok
  def migrate do
    :ok = Application.ensure_loaded(:tactics)
    {:ok, _, _} = Ecto.Migrator.with_repo(Tactics.Repo, &Ecto.Migrator.run(&1, :up, all: true))
    :ok
  end
end
