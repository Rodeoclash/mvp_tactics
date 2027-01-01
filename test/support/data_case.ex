defmodule Tactics.DataCase do
  @moduledoc """
  The case for tests that use the database. Changes are rolled back after every test.
  """

  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      import Ecto.Query

      alias Tactics.Repo
    end
  end

  setup tags do
    setup_sandbox(tags)
  end

  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Tactics.Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
  end
end
