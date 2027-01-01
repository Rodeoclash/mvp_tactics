defmodule TacticsWeb.ConnCase do
  @moduledoc """
  The case for tests that need a connection. Changes to the database are rolled back after
  every test.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      use TacticsWeb, :verified_routes

      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import Plug.Conn

      @endpoint TacticsWeb.Endpoint
    end
  end

  setup tags do
    Tactics.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
