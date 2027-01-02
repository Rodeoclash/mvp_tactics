defmodule Tactics.Simulations.Report do
  @moduledoc false
  # The tables of a run, in Markdown.

  alias Tactics.Sim
  alias Tactics.Simulations
  alias Tactics.Simulations.Match

  @spec markdown([Match.t()], Simulations.setup(), Sim.roster(), [Sim.gun()], max_turns :: pos_integer) :: String.t()
  def markdown(matches, setup, roster, guns, max_turns) do
    people = Map.new(roster, &{&1.id, &1})
    shots = for match <- matches, shot <- match.shots, do: Map.put(shot, :by, people[shot.shooter])
    deaths = for match <- matches, %{id: id, arriving: arriving} <- match.deaths, do: {people[id], arriving}

    """
    ## #{setup.map}, #{length(matches)} matches

    #{table(["Side", "Guns", "Wins", "Share", "Median turn of its first shot", "Members who never fired"], sides(matches, roster))}

    #{table(["Gun", "Shots", "Hits", "Hit rate", "At glass", "Damage", "Kills", "Deaths of its carriers", "Of them unarmed after a move", "Kill distance, median", "90th percentile"], guns(shots, deaths, roster, guns))}

    #{table(["Turns, median", "90th percentile", "Reached turn #{max_turns}", "Characters who never fired"], [length_row(matches, roster)])}
    """
  end

  defp sides(matches, roster) do
    total = length(matches)
    wins = Enum.frequencies_by(matches, & &1.outcome)

    rows =
      for members <- Enum.chunk_by(roster, & &1.side) do
        [%{side: side} | _] = members
        won = Map.get(wins, {:won, side}, 0)
        ids = Enum.map(members, & &1.id)
        firsts = for match <- matches, %{turn: turn} <- [Enum.find(match.shots, &(&1.shooter in ids))], do: turn

        [
          side_name(side),
          Enum.map_join(members, ", ", & &1.gun),
          won,
          share(won, total),
          percentile(firsts, 50),
          share(never_fired(matches, ids), total * length(ids))
        ]
      end

    draws = Map.get(wins, :draw, 0)
    rows ++ [["Draw", "", draws, share(draws, total), "", ""]]
  end

  # Those of the hostiles apart, because other rules plan for them.
  defp guns(shots, deaths, roster, guns) do
    for hostile? <- [false, true], gun <- guns, Enum.any?(roster, &carries?(&1, gun, hostile?)) do
      fired = Enum.filter(shots, &carries?(&1.by, gun, hostile?))
      kills = Enum.filter(fired, & &1.killed)
      hits = Enum.count(fired, & &1.hit)
      distances = Enum.map(kills, & &1.distance)
      arrivals = for {character, arriving} <- deaths, carries?(character, gun, hostile?), do: arriving

      [
        if(hostile?, do: "#{gun.name} of hostiles", else: gun.name),
        length(fired),
        hits,
        share(hits, length(fired)),
        Enum.count(fired, & &1.pane),
        fired |> Enum.map(& &1.damage) |> Enum.sum(),
        length(kills),
        length(arrivals),
        share(Enum.count(arrivals, & &1), length(arrivals)),
        percentile(distances, 50),
        percentile(distances, 90)
      ]
    end
  end

  defp carries?(character, gun, hostile?), do: character.gun == gun.id and character.side == :hostile == hostile?

  defp length_row(matches, roster) do
    turns = Enum.map(matches, & &1.turns)
    total = length(matches)
    ids = Enum.map(roster, & &1.id)

    [
      percentile(turns, 50),
      percentile(turns, 90),
      share(Enum.count(matches, & &1.timed_out), total),
      share(never_fired(matches, ids), total * length(ids))
    ]
  end

  defp never_fired(matches, ids) do
    matches |> Enum.map(fn match -> length(ids -- Enum.map(match.shots, & &1.shooter)) end) |> Enum.sum()
  end

  defp side_name(:hostile), do: "Hostiles"
  defp side_name(side), do: side |> Atom.to_string() |> String.upcase()

  defp share(_part, 0), do: "-"
  defp share(part, whole), do: "#{decimal(100 * part / whole)} %"

  # The smallest value that is not less than so many percent of all of them.
  defp percentile([], _percent), do: "-"

  defp percentile(values, percent) do
    value = values |> Enum.sort() |> Enum.at(max(ceil(length(values) * percent / 100) - 1, 0))
    if is_float(value), do: decimal(value), else: value
  end

  defp decimal(number), do: :erlang.float_to_binary(number, decimals: 1)

  defp table(head, rows) do
    Enum.map_join([head, Enum.map(head, fn _ -> "---" end) | rows], "\n", &"| #{Enum.join(&1, " | ")} |")
  end
end
