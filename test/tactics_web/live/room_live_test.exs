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
    assert steps(ann) == List.duplicate("idle", 8)
    assert has_element?(ann, "#clock", "Turn 1 of")

    walk = %{"move" => [3, 11], "aim" => nil}
    render_hook(ann, "draft", walk)
    assert_reply(ann, %{ok: true, preview: %{end: %{tile: [3, 11]}}})
    assert steps(ann) == ["move" | List.duplicate("idle", 7)]
    assert has_element?(ann, "#plan-words", "Move 1 tile, without an aim.")

    # A probe is for the board alone.
    nowhere = %{walk | "move" => [0, 0]}
    render_hook(ann, "probe", nowhere)
    assert_reply(ann, %{ok: false, reason: :not_walkable, text: "Nobody can stand there"})
    refute has_element?(ann, "#refusal")
    render_hook(ann, "draft", nowhere)
    assert has_element?(ann, "#refusal", "Nobody can stand there")
    assert has_element?(ann, "#plan-words", "Move 1 tile")
    render_hook(ann, "draft", walk)
    refute has_element?(ann, "#refusal")

    ann |> element("#ready-button") |> render_click()
    catch_up(room_id, [ann])
    assert_push_event(ann, "locked", %{locked: true})
    assert has_element?(ann, "#status", "locked in")
    assert has_element?(ann, "#action-aim[disabled]")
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

  test "the panel tells the plan, and that an aim is held over the end of a turn" do
    room_id = room()
    path = ~p"/r/#{room_id}"
    {_, ann} = enter(path, "Ann")
    {_, bob} = enter(path, "Bob")
    for {view, squad} <- [{ann, "a"}, {bob, "a"}], do: view |> element("#join-#{squad}") |> render_click()
    ann |> element("#add-sentry") |> render_click()

    ann |> element("#gun-shotgun") |> render_click()
    assert has_element?(ann, "#gun-shotgun[aria-pressed=true]")
    assert has_element?(bob, "#player-1 .player-gun", "Shotgun")
    for view <- [ann, bob], do: view |> element("#lobby-ready") |> render_click()

    assert has_element?(ann, "#gun", "Shotgun")
    assert has_element?(bob, "#mate-1 .mate-gun", "Shotgun")
    assert has_element?(ann, "#action-clear[disabled]")
    render_hook(ann, "draft", %{"move" => [4, 11], "aim" => [5, 9]})
    assert has_element?(ann, "#plan-words", "Move 2 tiles, then aim. Armed in step 4. Up to 3 shots.")
    assert steps(ann) == ["move", "move", "arm" | List.duplicate("armed", 5)]

    ann |> element("#ready-button") |> render_click()
    assert has_element?(ann, "#status", "Waiting for Bob")
    assert has_element?(bob, "#mate-1[data-state=ready]", "Ann")
    bob |> element("#ready-button") |> render_click()
    catch_up(room_id, [ann])
    assert_push_event(ann, "planning", %{turn: 2})

    assert has_element?(ann, "#plan-words", "Holding your aim. Armed in step 1. Up to 4 shots.")
    render_hook(ann, "draft", %{"move" => [5, 11], "aim" => nil})
    assert has_element?(ann, "#plan-words", "Move 1 tile, without an aim.")
  end

  # What the bar says of each step.
  defp steps(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("#steps [data-state]")
    |> LazyHTML.attribute("data-state")
  end

  test "says so when there is no such room" do
    {_, view} = enter(~p"/r/nowhere", "Ann")
    assert has_element?(view, "#notice", "no such room")
  end
end
