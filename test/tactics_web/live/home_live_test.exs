defmodule TacticsWeb.HomeLiveTest do
  use TacticsWeb.ConnCase, async: true

  test "creates a room and goes there", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert {:error, {:live_redirect, %{to: "/r/" <> _ = path}}} = view |> element("#create-room") |> render_click()

    {:ok, room, _html} = live(conn, path)
    assert has_element?(room, "#name-form")
  end
end
