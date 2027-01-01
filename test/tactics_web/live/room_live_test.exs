defmodule TacticsWeb.RoomLiveTest do
  use TacticsWeb.ConnCase, async: true

  alias Tactics.Rooms

  # Goes in by the form, as a browser does.
  defp enter(path, name) do
    conn = post(build_conn(), path <> "/name", %{"name" => name})
    assert redirected_to(conn) == path
    {:ok, view, _html} = live(conn, path)
    {conn, view}
  end

  test "from the lobby into a match, and back in after a reload" do
    {:ok, room_id} = Rooms.create(planning_seconds: 0)
    path = ~p"/r/#{room_id}"
    {conn, ann} = enter(path, " Ann ")
    {_, bob} = enter(path, "Bob")

    assert has_element?(ann, "#side-none", "Bob")
    assert has_element?(ann, "#share-link[value$='#{path}']")
    assert has_element?(ann, "#lobby-ready[disabled]")

    ann |> element("#join-a") |> render_click()
    bob |> element("#join-b") |> render_click()
    bob |> element("#add-hunter") |> render_click()
    ann |> element("#add-sentry") |> render_click()
    ann |> element("#side-hostile li", "hunter") |> has_element?() |> assert()
    ann |> element("#side-hostile li:first-child button") |> render_click()
    refute has_element?(bob, "#side-hostile li", "hunter")
    assert has_element?(bob, "#side-hostile li", "sentry")

    ann |> element("#lobby-ready") |> render_click()
    assert has_element?(bob, "#side-a li", "ready")
    bob |> element("#lobby-ready") |> render_click()

    constants = Application.fetch_env!(:tactics, Tactics.Sim)[:constants]

    shown =
      Map.new(Keyword.take(constants, [:steps_per_turn, :points_per_turn, :sight_arc_deg, :weapon_range, :sight_range]))

    assert_push_event(ann, "planning", %{turn: 1, you: 1, max_health: 100, names: %{1 => "Ann"}, constants: ^shown})
    assert_push_event(ann, "locked", %{locked: false})
    assert has_element?(ann, "#board[phx-hook=Board]")

    walk = %{"hold" => false, "orders" => [["go", [3, 11]]]}
    render_hook(ann, "draft", walk)
    assert_reply(ann, %{ok: true, preview: %{end: %{tile: [3, 11]}}})
    render_hook(ann, "probe", %{walk | "orders" => [["go", [0, 0]]]})
    assert_reply(ann, %{ok: false, reason: :not_walkable})

    ann |> element("#match") |> render_keydown(%{"key" => "Enter"})
    assert_push_event(ann, "locked", %{locked: true})
    assert has_element?(ann, "#ready-list", "Ann")
    assert has_element?(bob, "#ready-list", "nobody")

    {:ok, again, _html} = live(conn, path)
    assert_push_event(again, "planning", %{draft: ^walk})
    assert_push_event(again, "locked", %{locked: true})
    assert has_element?(ann, "#notice", "another tab")

    {_, cat} = enter(path, "Cat")
    assert has_element?(cat, "#notice", "A match is running")
  end

  test "says so when there is no such room" do
    {_, view} = enter(~p"/r/nowhere", "Ann")
    assert has_element?(view, "#notice", "no such room")
  end
end
