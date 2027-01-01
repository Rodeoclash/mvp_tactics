defmodule Tactics.Sim.MapFile do
  @moduledoc false

  alias Tactics.Sim.Board
  alias Tactics.Sim.Pathfinder

  @tiles %{"#" => :wall, "." => :floor, "o" => :low, "+" => :door}
  @min_posts 8

  @spec load(json :: binary) :: {:ok, Board.t()} | {:error, atom}
  def load(json) do
    with {:ok, file} <- decode(json),
         %{"rows" => rows, "starts" => starts, "posts" => posts} = file,
         {:ok, board} <- parse_rows(rows),
         {:ok, starts} <- parse_starts(board, starts),
         {:ok, posts} <- parse_posts(board, posts),
         :ok <- check_distinct(starts.a ++ starts.b ++ Enum.map(posts, & &1.tile)) do
      digest = :crypto.hash(:sha256, :erlang.term_to_binary({rows, starts.a, starts.b, Enum.map(posts, &post_key/1)}))
      {:ok, %{board | starts: starts, posts: posts, digest: digest}}
    end
  end

  defp decode(json) do
    case Jason.decode(json) do
      {:ok, %{"rows" => _, "starts" => _, "posts" => _} = file} -> {:ok, file}
      {:ok, _} -> {:error, :invalid_map}
      {:error, _} -> {:error, :invalid_json}
    end
  end

  defp parse_rows([first | _] = rows) when is_binary(first) do
    width = String.length(first)

    if width > 0 and Enum.all?(rows, &(is_binary(&1) and String.length(&1) == width)) do
      tiles = Enum.flat_map(rows, fn row -> row |> String.graphemes() |> Enum.map(&@tiles[&1]) end)

      if nil in tiles do
        {:error, :unknown_tile}
      else
        {:ok,
         %Board{
           width: width,
           height: length(rows),
           rows: rows,
           grid: List.to_tuple(tiles),
           starts: %{a: [], b: []},
           posts: [],
           digest: ""
         }}
      end
    else
      {:error, :invalid_rows}
    end
  end

  defp parse_rows(_), do: {:error, :invalid_rows}

  defp parse_starts(board, %{"a" => a, "b" => b}) do
    with {:ok, a} <- parse_floors(board, a), {:ok, b} <- parse_floors(board, b) do
      {:ok, %{a: a, b: b}}
    else
      :error -> {:error, :invalid_starts}
    end
  end

  defp parse_starts(_board, _), do: {:error, :invalid_starts}

  defp parse_posts(_board, posts) when not is_list(posts), do: {:error, :invalid_posts}
  defp parse_posts(_board, posts) when length(posts) < @min_posts, do: {:error, :too_few_posts}

  defp parse_posts(board, posts) do
    parsed = Enum.map(posts, &parse_post(board, &1))
    if :error in parsed, do: {:error, :invalid_posts}, else: {:ok, parsed}
  end

  defp parse_post(board, %{"tile" => tile, "facing" => [dx, dy], "route" => [_ | _] = route})
       when dx in -1..1 and dy in -1..1 and {dx, dy} != {0, 0} do
    with {:ok, [tile]} <- parse_floors(board, [tile]),
         {:ok, route} <- parse_floors(board, route),
         {x, y} = tile,
         true <- Board.inside?(board, {x + dx, y + dy}),
         true <- Enum.all?(route, &reachable?(board, tile, &1)) do
      %{tile: tile, facing: {dx, dy}, route: route}
    else
      _ -> :error
    end
  end

  defp parse_post(_board, _), do: :error

  defp parse_floors(board, tiles) when is_list(tiles) do
    parsed =
      Enum.map(tiles, fn
        [x, y] when is_integer(x) and is_integer(y) -> {x, y}
        _ -> nil
      end)

    if Enum.all?(parsed, &(&1 && Board.inside?(board, &1) && Board.at(board, &1) == :floor)),
      do: {:ok, parsed},
      else: :error
  end

  defp parse_floors(_board, _), do: :error

  defp reachable?(board, from, to), do: Pathfinder.path(board, MapSet.new(), MapSet.new(), from, to) != :error

  defp check_distinct(tiles), do: if(tiles == Enum.uniq(tiles), do: :ok, else: {:error, :tile_used_twice})

  defp post_key(post), do: {post.tile, post.facing, post.route}
end
