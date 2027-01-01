defmodule TacticsWeb.HomeLiveTest do
  use TacticsWeb.ConnCase, async: true

  test "says that the harness is not built yet", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/")

    assert html =~ "The harness is not built yet."
  end
end
