defmodule TacticsWeb.DemoControllerTest do
  # Not async: a room writes its match to the database from its own process.
  use TacticsWeb.ConnCase, async: false

  import Tactics.RoomHelpers
  import Tactics.SimHelpers, only: [draft: 1]

  alias Tactics.Matches
  alias Tactics.Matches.Match
  alias Tactics.Repo

  # Names that appear nowhere else.
  @players [{"zebedee", :a}, {"quillon", :a}, {"wilhelmina", :d}]

  # Plays a match of two turns in a room, and returns the id of its record.
  defp play do
    room = room(max_turns: 2)
    start_match(room, @players, [:patrol])

    for turn <- 1..2, {token, _} <- @players do
      assert_receive {^token, :planning, %{turn: ^turn}}
      {:ok, _} = act(room, token, {:draft, draft([17, 14])})
      :ok = act(room, token, {:ready, true})
    end

    assert_receive {"zebedee", :ended, %{outcome: :draw}}
    [%{id: id} | _] = Matches.list(1)
    id
  end

  test "lists the matches, newest first, each with a link to its file", %{conn: conn} do
    assert conn |> get(~p"/demos") |> html_response(200) =~ "No match has been recorded yet"

    older = play()
    newer = play()
    page = conn |> get(~p"/demos") |> html_response(200) |> LazyHTML.from_document()

    assert page |> LazyHTML.query("#demos tbody tr") |> LazyHTML.attribute("id") == ["demo-#{newer}", "demo-#{older}"]
    assert page |> LazyHTML.query("#demos a") |> LazyHTML.attribute("href") == [~p"/demos/#{newer}", ~p"/demos/#{older}"]

    cells = page |> LazyHTML.query("#demo-#{newer} td") |> Enum.map(&LazyHTML.text/1)
    today = Date.to_iso8601(Date.utc_today())
    assert [ended, "yard01", "2", "2", "0", "0", "1", "1", "Nobody, a draw", "dev", "4", "Download"] = cells
    heads = page |> LazyHTML.query("#demos th") |> Enum.map(&LazyHTML.text/1)
    assert Enum.slice(heads, 3, 5) == ["Squad A", "Squad B", "Squad C", "Squad D", "Hostiles"]
    assert ended =~ ~r/^#{today} \d\d:\d\d$/

    refute LazyHTML.text(page) =~ ~r/zebedee|quillon|wilhelmina/i
  end

  test "sends a demo as a file that plays again the same, without the names of players", %{conn: conn} do
    id = play()
    conn = conn |> put_req_header("accept", "application/json") |> get(~p"/demos/#{id}")

    json = response(conn, 200)
    assert ["application/json" <> _] = get_resp_header(conn, "content-type")

    file_name = "tactics-#{id}-yard01-#{Date.utc_today()}.json"
    assert get_resp_header(conn, "content-disposition") == [~s(attachment; filename="#{file_name}")]

    assert %{"format" => 4, "build" => "dev", "turns" => [_, _]} = Jason.decode!(json)
    assert :ok = json |> Matches.read_demo!() |> Matches.verify()
    refute json =~ ~r/zebedee|quillon|wilhelmina/i
  end

  test "says of a demo of an older format that it cannot be played again", %{conn: conn} do
    id = play()
    Repo.update_all(Match, set: [format: 1])
    page = conn |> get(~p"/demos") |> html_response(200) |> LazyHTML.from_document()
    assert page |> LazyHTML.query("#demo-#{id}") |> LazyHTML.text() =~ "1 (cannot be played again)"
    assert conn |> get(~p"/demos/#{id}") |> response(200)
  end

  test "knows nothing of a demo that does not exist", %{conn: conn} do
    for id <- ["0", "-1", "999999999", "99999999999999999999999", "1x", "latest"] do
      assert conn |> get("/demos/#{id}") |> response(404)
    end
  end
end
