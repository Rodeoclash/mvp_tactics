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
    ann |> element("#add-patrol") |> render_click()
    ann |> element("#side-hostile li", "hunter") |> has_element?() |> assert()
    ann |> element("#side-hostile li:first-child button") |> render_click()
    refute has_element?(bob, "#side-hostile li", "hunter")
    assert has_element?(bob, "#side-hostile li", "patrol")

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
    assert has_element?(ann, "#round[data-phase=planning] #turn", ~r{Turn\s+1\s+/})

    walk = %{"move" => [3, 11], "aim" => nil}
    render_hook(ann, "draft", walk)
    assert_reply(ann, %{ok: true, preview: %{end: %{tile: [3, 11]}}})
    # Without an aim, a move aims ahead.
    walked = ["move", "arm" | List.duplicate("armed", 6)]
    assert steps(ann) == walked

    # A probe is for the board alone, and a refused draft leaves the plan before it.
    render_hook(ann, "probe", %{walk | "move" => [5, 11]})
    assert_reply(ann, %{ok: true})
    assert steps(ann) == walked
    nowhere = %{walk | "move" => [0, 0]}
    render_hook(ann, "draft", nowhere)
    assert_reply(ann, %{ok: false, reason: :not_walkable})
    assert steps(ann) == walked

    ann |> element("#ready-button") |> render_click()
    catch_up(room_id, [ann])
    assert_push_event(ann, "locked", %{locked: true})
    assert has_element?(ann, "#ready-button[aria-pressed=true]")
    assert has_element?(ann, "#action-aim[disabled]")
    # Of another squad nothing is told.
    refute has_element?(bob, "#match", "Ann")

    {:ok, again, _html} = live(conn, path)
    catch_up(room_id, [ann, again])
    assert_push_event(again, "planning", %{draft: ^walk})
    assert_push_event(again, "locked", %{locked: true})
    assert has_element?(ann, "#notice", "another tab")

    {_, cat} = enter(path, "Cat")
    assert has_element?(cat, "#notice", "A match is running")
  end

  test "the boxes show the plan, the squad, and an aim held over the end of a turn" do
    room_id = room()
    path = ~p"/r/#{room_id}"
    {_, ann} = enter(path, "Ann")
    {_, bob} = enter(path, "Bob")
    for {view, squad} <- [{ann, "a"}, {bob, "a"}], do: view |> element("#join-#{squad}") |> render_click()
    ann |> element("#add-hunter") |> render_click()

    ann |> element("#gun-shotgun") |> render_click()
    assert has_element?(ann, "#gun-shotgun[aria-pressed=true]")
    assert has_element?(bob, "#player-1 .player-gun", "Shotgun")
    for view <- [ann, bob], do: view |> element("#lobby-ready") |> render_click()

    assert has_element?(ann, "#gun", "Shotgun")
    assert has_element?(bob, "#member-1 .member-gun", "Shotgun")
    assert has_element?(ann, "#action-clear[disabled]")
    render_hook(ann, "draft", %{"move" => [4, 11], "aim" => [5, 9]})
    assert steps(ann) == ["move", "move", "arm" | List.duplicate("armed", 5)]

    ann |> element("#ready-button") |> render_click()
    assert has_element?(ann, "#member-1[data-state=ready]", "Ann")
    assert has_element?(ann, "#member-2[data-state=planning]", "Bob")
    assert has_element?(bob, "#member-1[data-state=ready]", "Ann")
    bob |> element("#ready-button") |> render_click()
    catch_up(room_id, [ann])
    assert_push_event(ann, "planning", %{turn: 2})

    assert steps(ann) == List.duplicate("armed", 8)
    render_hook(ann, "draft", %{"move" => [5, 11], "aim" => nil})
    assert steps(ann) == ["move", "arm" | List.duplicate("armed", 6)]
  end

  test "bots join a squad in the lobby and play in it" do
    room_id = room()
    {_, ann} = enter(~p"/r/#{room_id}", "Ann")
    ann |> element("#join-a") |> render_click()
    for side <- ["a", "a", "b"], do: ann |> element("#add-bot-#{side}") |> render_click()
    assert has_element?(ann, "#side-b li", "Bot")
    ann |> element("#side-a li[id^=bot-]:last-child button") |> render_click()
    ann |> element("#side-b li[id^=bot-] button") |> render_click()
    refute has_element?(ann, "#side-b li")
    ann |> element("#add-hunter") |> render_click()
    ann |> element("#lobby-ready") |> render_click()

    # It has planned before anybody else has.
    assert has_element?(ann, "#squad li[data-state=ready]", "Bot")
    assert has_element?(ann, "#squad li[data-state=planning]", "Ann")
  end

  test "the lobby has a column for each of the four squads" do
    {_, ann} = enter(~p"/r/#{room()}", "Ann")
    page = ann |> render() |> LazyHTML.from_document()
    columns = LazyHTML.query(page, "#squads > section")
    assert LazyHTML.attribute(columns, "id") == ["side-a", "side-b", "side-c", "side-d"]
    assert LazyHTML.attribute(columns, "data-side") == ["a", "b", "c", "d"]
    assert page |> LazyHTML.query("#squads h2") |> Enum.map(&LazyHTML.text/1) == for(x <- ~w(A B C D), do: "Squad #{x}")

    for side <- ~w(a b c d), do: ann |> element("#add-bot-#{side}") |> render_click()
    for side <- ~w(a b c d), do: assert(has_element?(ann, "#side-#{side} li", "Bot"))
  end

  test "a player joins squad D, and its match says so" do
    room_id = room()
    {_, ann} = enter(~p"/r/#{room_id}", "Ann")
    ann |> element("#join-d") |> render_click()
    assert has_element?(ann, "#side-d li", "Ann")
    refute has_element?(ann, "#side-none li")
    ann |> element("#add-bot-c") |> render_click()
    ann |> element("#lobby-ready") |> render_click()
    catch_up(room_id, [ann])

    assert has_element?(ann, "#squad[data-side=d] h2", "Squad D")
    assert has_element?(ann, "#squad li", "Ann")
    refute has_element?(ann, "#squad li", "Bot")
    assert_push_event(ann, "planning", %{view: %{side: :d}})
  end

  test "the end of a match says who won, in the match and in the lobby" do
    for {outcome, side, in_match, in_lobby} <- [
          {{:won, :c}, "[data-side=c]", "Squad C", "Squad C won"},
          {{:won, :hostile}, ":not([data-side])", "Hostiles", "The hostiles won"},
          {:draw, ":not([data-side])", "None, a draw", "Draw"}
        ] do
      room_id = room()
      {_, ann} = enter(~p"/r/#{room_id}", "Ann")
      ann |> element("#join-a") |> render_click()
      send(ann.pid, {:room, :lobby, %{lobby(ann) | last_outcome: outcome}})
      assert has_element?(ann, "#last-outcome strong#{side}", in_lobby)

      ann |> element("#add-hunter") |> render_click()
      ann |> element("#lobby-ready") |> render_click()
      catch_up(room_id, [ann])
      assert_push_event(ann, "planning", %{view: view})
      send(ann.pid, {:room, :ended, %{outcome: outcome, view: view}})
      assert has_element?(ann, "#outcome dd#{side}", in_match)
    end
  end

  # What the room told the page last.
  defp lobby(view), do: :sys.get_state(view.pid).socket.assigns.lobby

  test "a new name is shown to everybody, and outlives a reload" do
    path = ~p"/r/#{room()}"
    {conn, ann} = enter(path, "Ann")
    {_, bob} = enter(path, "Bob")

    form = form(ann, "#name-form", %{"name" => " Eve "})
    render_submit(form)
    assert has_element?(bob, "#side-none", "Eve")
    refute has_element?(bob, "#side-none", "Ann")

    conn = follow_trigger_action(form, conn)
    assert redirected_to(conn) == path
    {:ok, again, _html} = live(conn, path)
    assert has_element?(again, "#your-name strong", "Eve")
    assert has_element?(bob, "#side-none", "Eve")

    # Nor is the name asked for in the next room.
    {:ok, next, _html} = live(conn, ~p"/r/#{room()}")
    assert has_element?(next, "#your-name strong", "Eve")
  end

  test "anybody picks the map, and everybody sees it" do
    path = ~p"/r/#{room()}"
    {_, ann} = enter(path, "Ann")
    {_, bob} = enter(path, "Bob")
    assert has_element?(bob, "#map-yard01[aria-pressed=true]")

    ann |> element("#map-office01") |> render_click()
    assert has_element?(bob, "#map-office01[aria-pressed=true]")
    assert has_element?(bob, "#map-yard01[aria-pressed=false]")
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
