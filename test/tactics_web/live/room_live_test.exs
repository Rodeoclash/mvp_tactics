defmodule TacticsWeb.RoomLiveTest do
  use TacticsWeb.ConnCase, async: true

  import Tactics.RoomHelpers, only: [room: 0, settle: 1]

  # Goes in by the form, as a browser does.
  defp enter(path, name) do
    conn = post(build_conn(), path <> "/name", %{"name" => name})
    assert redirected_to(conn) == path
    {:ok, view, _html} = live(conn, path)
    {conn, view}
  end

  # Waits until the room and the pages have handled all that came of the last action, and the
  # events for the board have reached the test.
  defp catch_up(room_id, views) do
    settle(room_id)
    for view <- views, do: render(view)
  end

  test "from the lobby into a match, and back in after a reload" do
    room_id = room()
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
    catch_up(room_id, [ann, bob])

    constants = Application.fetch_env!(:tactics, Tactics.Sim)[:constants]

    # Each of them is the value from the config.
    assert_push_event(ann, "planning", %{turn: 1, you: 1, max_health: 100, names: %{1 => "Ann"}, constants: shown})
    assert Enum.sort(shown) == constants |> Keyword.take(Map.keys(shown)) |> Enum.sort()
    assert_push_event(ann, "locked", %{locked: false})
    assert has_element?(ann, "#board[phx-hook=Board]")
    assert dots(ann) == %{"left" => 8}

    walk = %{"hold" => false, "orders" => [["go", [3, 11]]]}
    render_hook(ann, "draft", walk)
    assert_reply(ann, %{ok: true, preview: %{end: %{tile: [3, 11]}}})
    assert dots(ann) == %{"left" => 7, "spent" => 1}
    assert has_element?(ann, "#order-1[data-step='1']", "Move 1 tile")

    # A probe is for the board alone.
    nowhere = %{walk | "orders" => [["go", [0, 0]]]}
    render_hook(ann, "probe", nowhere)
    assert_reply(ann, %{ok: false, reason: :not_walkable, text: "Nobody can stand there"})
    refute has_element?(ann, "#refusal")
    render_hook(ann, "draft", nowhere)
    assert has_element?(ann, "#refusal", "Nobody can stand there")
    assert has_element?(ann, "#order-1", "Move 1 tile")
    render_hook(ann, "draft", walk)
    refute has_element?(ann, "#refusal")

    ann |> element("#ready-button") |> render_click()
    catch_up(room_id, [ann])
    assert_push_event(ann, "locked", %{locked: true})
    assert has_element?(ann, "#status", "locked in")
    assert has_element?(ann, "#action-wait[disabled]")
    # Of another squad nothing is told.
    refute has_element?(bob, "#panel", "Ann")

    {:ok, again, _html} = live(conn, path)
    catch_up(room_id, [ann, again])
    assert_push_event(again, "planning", %{draft: ^walk})
    assert_push_event(again, "locked", %{locked: true})
    assert has_element?(ann, "#notice", "another tab")

    {_, cat} = enter(path, "Cat")
    assert has_element?(cat, "#notice", "A match is running")
  end

  test "the panel tells where points went: the plan, a held cone, and the bank" do
    room_id = room()
    path = ~p"/r/#{room_id}"
    {_, ann} = enter(path, "Ann")
    {_, bob} = enter(path, "Bob")
    for {view, squad} <- [{ann, "a"}, {bob, "a"}], do: view |> element("#join-#{squad}") |> render_click()
    ann |> element("#add-sentry") |> render_click()
    for view <- [ann, bob], do: view |> element("#lobby-ready") |> render_click()

    assert has_element?(ann, "#action-hold[disabled]")
    watch = %{"hold" => false, "orders" => [["wait"], ["overwatch", [5, 11], "medium"]]}
    render_hook(ann, "draft", watch)
    assert has_element?(ann, "#order-2[data-step='3']", "Overwatch medium, up from step 4")
    assert has_element?(ann, "#order-2 b", "2 points")
    assert has_element?(ann, "#banks", "4")

    ann |> element("#ready-button") |> render_click()
    assert has_element?(ann, "#status", "Waiting for Bob")
    assert has_element?(bob, "#mate-1[data-state=ready]", "Ann")
    bob |> element("#ready-button") |> render_click()
    catch_up(room_id, [ann])
    assert_push_event(ann, "planning", %{turn: 2})

    # The cone is held unless the player says otherwise, until the plan acts in step 1.
    assert dots(ann) == %{"left" => 2, "upkeep" => 6, "banked" => 4}
    assert has_element?(ann, "#action-hold[aria-pressed=true]", "6 points")
    render_hook(ann, "draft", %{"hold" => true, "orders" => [["go", [5, 11]]]})
    assert dots(ann) == %{"left" => 6, "spent" => 2, "banked" => 3, "banked-spent" => 1}
    assert has_element?(ann, "#order-1 b", "2 points + 1 banked")
    assert has_element?(ann, "#action-hold[aria-pressed=false]", "drops")
  end

  # How many there are of each.
  defp dots(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query(".dots [data-state]")
    |> LazyHTML.attribute("data-state")
    |> Enum.frequencies()
  end

  test "says so when there is no such room" do
    {_, view} = enter(~p"/r/nowhere", "Ann")
    assert has_element?(view, "#notice", "no such room")
  end
end
