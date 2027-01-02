defmodule TacticsWeb.DemoHTML do
  @moduledoc false
  use TacticsWeb, :html

  alias TacticsWeb.Panel

  def index(assigns) do
    ~H"""
    <main>
      <h1>Demos</h1>
      <p>
        The last {@most_listed} matches, newest first. A demo is a JSON file with everything that it
        takes to play the match again on the same build. It has no names of players. Demos of an older
        format are from before the rules changed, and cannot be played again.
      </p>
      <p :if={@demos == []}>No match has been recorded yet.</p>
      <table :if={@demos != []} id="demos">
        <thead>
          <tr>
            <th>Ended (UTC)</th>
            <th>Map</th>
            <th>Turns</th>
            <th :for={squad <- @squads}>{Panel.side_text(squad)}</th>
            <th>Hostiles</th>
            <th>Won by</th>
            <th>Build</th>
            <th>Format</th>
            <th>Demo</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={demo <- @demos} id={"demo-#{demo.id}"}>
            <td>{Calendar.strftime(demo.ended_at, "%Y-%m-%d %H:%M")}</td>
            <td>{demo.map}</td>
            <td>{demo.turns}</td>
            <td :for={squad <- @squads}>{demo.squads[squad]}</td>
            <td>{demo.hostiles}</td>
            <td>{winner(demo.outcome)}</td>
            <td title={demo.build}>{String.slice(demo.build, 0, 7)}</td>
            <td>{demo.format}{if not demo.replays, do: " (cannot be played again)"}</td>
            <td><a href={~p"/demos/#{demo.id}"}>Download</a></td>
          </tr>
        </tbody>
      </table>
      <p><a href={~p"/"}>Back to the front page</a></p>
    </main>
    """
  end

  defp winner(:draw), do: "Nobody, a draw"
  defp winner({:won, :hostile}), do: "Hostiles"
  defp winner({:won, squad}), do: Panel.side_text(squad)
end
