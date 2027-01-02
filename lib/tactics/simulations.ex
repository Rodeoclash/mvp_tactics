defmodule Tactics.Simulations do
  @moduledoc """
  Plays whole matches with nobody at the controls, and adds up what happened: to see whether a gun
  or a start wins more than its share when everybody plays like a bot. `just sim` runs it.

  Every squad is made of bots, which plan as in a room. There is no room, no clock, and no database.
  Match `n` of a run always has the seed `n`, so a run with the same setup on the same rules gives
  the same report.
  """

  use Boundary, deps: [Tactics.Matches, Tactics.Sim]

  alias Tactics.Matches
  alias Tactics.Sim
  alias Tactics.Simulations.Match
  alias Tactics.Simulations.Report

  @type setup :: %{
          # The name of a file in `priv/maps/`, without its ending
          map: String.t(),
          matches: pos_integer,
          # The gun of each member. A squad that is not there is not in the matches
          squads: %{Sim.squad() => [Sim.gun_id(), ...]},
          # Dealt to the posts of the map in this order
          hostiles: [Sim.kind()]
        }

  @kinds %{"patrol" => :patrol, "hunter" => :hunter}
  @default_matches 200

  @doc """
  Runs what the arguments of `just sim` ask for, and prints the report. It prints how to use it if
  there are none. What makes no sense is printed as an error, and ends the program.
  """
  @spec main(argv :: [String.t()]) :: :ok
  def main(argv) when is_list(argv) do
    config = config()

    case parse(argv, config) do
      :help ->
        IO.puts(help(config))

      {:ok, setup} ->
        IO.puts(report(setup))

      {:error, message} ->
        IO.puts(:stderr, "#{message}\n\n#{help(config)}")
        exit({:shutdown, 1})
    end
  end

  @doc "Plays the matches, on every core, and returns the report as Markdown."
  @spec report(setup) :: String.t()
  def report(setup) when is_map(setup) do
    %{constants: constants, max_turns: max_turns} = config()
    map = Matches.load_map!(setup.map)
    roster = roster(setup, constants)

    1..setup.matches
    |> Task.async_stream(&Match.play(constants, map, &1, roster, max_turns), timeout: :infinity)
    |> Enum.map(fn {:ok, match} -> match end)
    |> Report.markdown(setup, roster, Sim.guns(constants), max_turns)
  end

  # Numbered like in a room: the squads in their order, and then the hostiles.
  defp roster(setup, constants) do
    bots = for {side, guns} <- Enum.sort(setup.squads), gun <- guns, do: %{side: side, kind: :bot, gun: gun}
    hostiles = for kind <- setup.hostiles, do: %{side: :hostile, kind: kind, gun: Sim.default_gun(constants, kind)}
    for {entry, id} <- Enum.with_index(bots ++ hostiles, 1), do: Map.put(entry, :id, id)
  end

  defp config do
    rules = Application.fetch_env!(:tactics, Sim)
    rooms = Application.fetch_env!(:tactics, Tactics.Rooms)

    rooms
    |> Keyword.take([:max_turns, :team_size, :max_hostiles, :maps])
    |> Map.new()
    |> Map.merge(Map.new(rules))
  end

  defp parse(argv, config) do
    switches = [map: :string, matches: :integer, hostiles: :string, help: :boolean]
    {opts, rest, invalid} = OptionParser.parse(argv, strict: switches ++ Enum.map(config.squads, &{&1, :string}))
    unknown = rest ++ Enum.map(invalid, &elem(&1, 0))

    cond do
      argv == [] or opts[:help] -> :help
      unknown != [] -> {:error, "Not understood: #{Enum.join(unknown, " ")}"}
      true -> check(opts, config)
    end
  end

  defp check(opts, config) do
    setup = %{
      map: Keyword.get(opts, :map, hd(config.maps)),
      matches: Keyword.get(opts, :matches, @default_matches),
      squads: for(side <- config.squads, guns = opts[side], into: %{}, do: {side, list(guns)}),
      hostiles: opts |> Keyword.get(:hostiles, "") |> list() |> Enum.map(&Map.get(@kinds, &1))
    }

    guns = Enum.map(Sim.guns(config.constants), & &1.id)
    sides = map_size(setup.squads) + min(length(setup.hostiles), 1)

    cond do
      setup.map not in config.maps ->
        {:error, "There is no map #{setup.map}"}

      setup.matches < 1 ->
        {:error, "There has to be a match"}

      not Enum.all?(setup.squads, fn {_, carried} -> squad?(carried, guns, config.team_size) end) ->
        {:error, "A squad is 1 to #{config.team_size} guns of #{Enum.join(guns, ", ")}"}

      nil in setup.hostiles or length(setup.hostiles) > config.max_hostiles ->
        {:error, "Hostiles are at most #{config.max_hostiles} of #{Enum.join(Map.keys(@kinds), ", ")}"}

      sides < 2 ->
        {:error, "A match needs two sides"}

      true ->
        {:ok, setup}
    end
  end

  defp squad?(carried, guns, team_size), do: length(carried) in 1..team_size and Enum.all?(carried, &(&1 in guns))

  defp list(text), do: String.split(text, ",", trim: true)

  defp help(config) do
    """
    Plays matches of bots, and prints as Markdown who won and what the guns did.

        just sim --a smg,smg,rifle --b shotgun,shotgun,shotgun
        just sim --map office01 --matches 50 --a smg,smg --hostiles patrol,hunter

    #{Enum.map_join(config.squads, "\n", &"--#{&1} GUNS          the gun of each member of squad #{&1}, at most #{config.team_size}")}
    --hostiles KINDS  #{Enum.join(Map.keys(@kinds), " or ")}, at most #{config.max_hostiles}, dealt to the posts in this order
    --map MAP         #{Enum.join(config.maps, " or ")}; #{hd(config.maps)} if left out
    --matches NUMBER  #{@default_matches} if left out

    Guns are #{Enum.map_join(Sim.guns(config.constants), ", ", & &1.id)}. A squad that is not named is not in
    the match. Match n always has the seed n, so the same run gives the same numbers again.
    """
  end
end
