defmodule TacticsWeb.HealthControllerTest do
  use TacticsWeb.ConnCase, async: true

  test "says ok, and starts no session", %{conn: conn} do
    conn = get(conn, ~p"/health/live")

    assert response(conn, 200) == "ok"
    assert get_resp_header(conn, "set-cookie") == []
  end
end
