defmodule Tactics.Sim.MapFile do
  @moduledoc false
  # Reads a map together with the types of terrains and objects that its palette names. What a
  # type is called matters only here and to the view: the rules get the properties.

  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder

  @min_posts 8

  @spec load(map_json :: binary, types_json :: binary, squads :: [atom]) :: {:ok, Board.t()} | {:error, atom}
  def load(map_json, types_json, squads) do
    with {:ok, types} <- decode(types_json, ["terrains", "objects"], :invalid_types),
         {:ok, types} <- parse_types(types),
         {:ok, file} <- decode(map_json, ["name", "levels", "palette", "starts", "posts"], :invalid_map),
         {:ok, name} <- parse_name(file["name"]),
         {:ok, palette} <- parse_palette(file["palette"], types),
         {:ok, board} <- parse_levels(file["levels"], palette),
         {:ok, starts} <- parse_starts(board, file["starts"], squads),
         {:ok, posts} <- parse_posts(board, file["posts"]),
         :ok <- check_distinct(Enum.map(Enum.concat(Map.values(starts)) ++ posts, & &1.tile)) do
      layout = layout(board, file["levels"], palette, types)
      board = %{board | name: name, starts: starts, posts: posts, layout: layout}
      {:ok, %{board | digest: digest(board)}}
    end
  end

  defp decode(json, keys, error) do
    case Jason.decode(json) do
      {:ok, %{} = file} -> if Enum.all?(keys, &is_map_key(file, &1)), do: {:ok, file}, else: {:error, error}
      {:ok, _} -> {:error, error}
      {:error, _} -> {:error, :invalid_json}
    end
  end

  defp parse_name(name) when is_binary(name) and name != "", do: {:ok, name}
  defp parse_name(_), do: {:error, :invalid_map}

  defp parse_types(%{"terrains" => %{} = terrains, "objects" => %{} = objects}) do
    with :ok <- check_ids(terrains, objects),
         {:ok, terrains} <- parse_all(terrains, &parse_type/1, :invalid_types),
         {:ok, objects} <- parse_all(objects, &parse_type/1, :invalid_types) do
      {:ok, %{terrains: Map.new(terrains), objects: Map.new(objects)}}
    end
  end

  defp parse_types(_), do: {:error, :invalid_types}

  # An id stands for one type only, because the view gets terrains and objects in one map.
  defp check_ids(terrains, objects) do
    if Enum.any?(Map.keys(terrains), &is_map_key(objects, &1)), do: {:error, :invalid_types}, else: :ok
  end

  defp parse_type({id, %{"height" => height, "colour" => colour, "walk" => walk, "see" => see, "cover" => cover} = type})
       when is_integer(height) and height >= 0 and is_binary(colour) and is_boolean(walk) and is_boolean(see) and
              is_boolean(cover) do
    # Only doors have the first, only glass the second, and only what has a model the third.
    extras = %{opens: Map.get(type, "opens", false), breaks: Map.get(type, "breaks", false), model: type["model"]}

    if colour =~ ~r/\A#[0-9a-f]{6}\z/ and valid_extras?(extras) do
      {id, Map.merge(extras, %{height: height, colour: colour, walk: walk, see: see, cover: cover})}
    end
  end

  defp parse_type(_), do: nil

  # The name of a model goes into an address.
  defp valid_extras?(%{opens: opens, breaks: breaks, model: model}) do
    is_boolean(opens) and is_boolean(breaks) and
      (model == nil or (is_binary(model) and model =~ ~r/\A[a-z0-9_]+\z/))
  end

  defp parse_palette(%{} = palette, types) do
    with {:ok, entries} <- parse_all(palette, &parse_entry(&1, types), :invalid_palette), do: {:ok, Map.new(entries)}
  end

  defp parse_palette(_, _types), do: {:error, :invalid_palette}

  # A turn is how the object is shown, in quarters clockwise. No rule reads it.
  defp parse_entry({char, %{"terrain" => terrain, "object" => object} = entry}, types) do
    known? = is_map_key(types.terrains, terrain) and (object == nil or is_map_key(types.objects, object))
    turn = Map.get(entry, "turn", 0)

    if known? and String.length(char) == 1 and turn in 0..3 do
      properties = properties(types.terrains[terrain], types.objects[object])
      {char, %{terrain: terrain, object: object, turn: turn, properties: properties}}
    end
  end

  defp parse_entry(_, _types), do: nil

  defp properties(terrain, nil), do: Map.take(terrain, [:walk, :see, :cover, :opens, :breaks])

  defp properties(terrain, object) do
    %{
      walk: terrain.walk and object.walk,
      see: terrain.see and object.see,
      cover: terrain.cover or object.cover,
      opens: object.opens,
      breaks: object.breaks
    }
  end

  # The rules know one level so far.
  defp parse_levels([[first | _] = rows], palette) when is_binary(first) do
    width = String.length(first)

    if width > 0 and Enum.all?(rows, &(is_binary(&1) and String.length(&1) == width)) do
      chars = Enum.flat_map(rows, &String.graphemes/1)

      with {:ok, tiles} <- parse_all(chars, &palette[&1][:properties], :unknown_tile) do
        {:ok,
         %Board{
           name: "",
           width: width,
           height: length(rows),
           layout: %{},
           grid: List.to_tuple(tiles),
           doors: places(tiles, width, :opens),
           panes: places(tiles, width, :breaks),
           starts: %{},
           posts: [],
           digest: ""
         }}
      end
    else
      {:error, :invalid_levels}
    end
  end

  defp parse_levels(_, _palette), do: {:error, :invalid_levels}

  defp places(tiles, width, property) do
    for {%{^property => true}, i} <- Enum.with_index(tiles), do: {rem(i, width), div(i, width)}
  end

  # Of every squad that there is.
  defp parse_starts(board, %{} = starts, squads) do
    with {:ok, starts} <- parse_all(squads, &parse_start(board, &1, starts[Atom.to_string(&1)]), :invalid_starts),
         do: {:ok, Map.new(starts)}
  end

  defp parse_starts(_board, _, _squads), do: {:error, :invalid_starts}

  defp parse_start(board, squad, places) when is_list(places) do
    places = Enum.map(places, &parse_place(board, &1))
    if nil not in places, do: {squad, places}
  end

  defp parse_start(_board, _squad, _), do: nil

  defp parse_posts(_board, posts) when not is_list(posts), do: {:error, :invalid_posts}
  defp parse_posts(_board, posts) when length(posts) < @min_posts, do: {:error, :too_few_posts}
  defp parse_posts(board, posts), do: parse_all(posts, &parse_post(board, &1), :invalid_posts)

  defp parse_post(board, %{"route" => [_ | _] = route} = post) do
    place = parse_place(board, post)
    route = Enum.map(route, &parse_tile(board, &1))

    if place != nil and nil not in route and looks_inside?(board, place) and
         Enum.all?(route, &reachable?(board, place.tile, &1)),
       do: Map.put(place, :route, route)
  end

  defp parse_post(_board, _), do: nil

  # A hostile watches the tile in front of its post.
  defp looks_inside?(board, place) do
    %{tile: {x, y}, facing: {dx, dy}} = place
    Board.inside?(board, {x + dx, y + dy})
  end

  # Where somebody stands as a match begins, and which way.
  defp parse_place(board, %{"tile" => tile, "facing" => [dx, dy]})
       when dx in -1..1 and dy in -1..1 and {dx, dy} != {0, 0} do
    if tile = parse_tile(board, tile), do: %{tile: tile, facing: {dx, dy}}
  end

  defp parse_place(_board, _), do: nil

  # Nobody begins in a doorway, because the door is closed then.
  defp parse_tile(board, [x, y]) when is_integer(x) and is_integer(y) do
    if Board.inside?(board, {x, y}) and Board.standable?(board, MapSet.new(), {x, y}), do: {x, y}
  end

  defp parse_tile(_board, _), do: nil

  # `parse` returns nil for what is not valid, and `error` is the reason to give then.
  defp parse_all(items, parse, error) do
    parsed = Enum.map(items, parse)
    if nil in parsed, do: {:error, error}, else: {:ok, parsed}
  end

  defp reachable?(board, from, to), do: Pathfinder.path(board, MapSet.new(), MapSet.new(), from, to) != :error

  defp check_distinct(tiles), do: if(tiles == Enum.uniq(tiles), do: :ok, else: {:error, :tile_used_twice})

  defp layout(board, levels, palette, types) do
    %{
      width: board.width,
      height: board.height,
      levels: levels,
      palette: Map.new(palette, fn {char, entry} -> {char, Map.take(entry, [:terrain, :object, :turn])} end),
      types: types.terrains |> Map.merge(types.objects) |> Map.new(fn {id, type} -> {id, Map.delete(type, :opens)} end)
    }
  end

  # Of what the rules read, and not of names and colours. The order of the keys of a map is
  # not fixed, so there are none in it.
  defp digest(board) do
    grid = for tile <- Tuple.to_list(board.grid), do: {tile.walk, tile.see, tile.cover, tile.opens, tile.breaks}
    starts = for {side, starts} <- Enum.sort(board.starts), start <- starts, do: {side, start.tile, start.facing}
    posts = for post <- board.posts, do: {post.tile, post.facing, post.route}
    :crypto.hash(:sha256, :erlang.term_to_binary({board.width, grid, starts, posts}))
  end
end
