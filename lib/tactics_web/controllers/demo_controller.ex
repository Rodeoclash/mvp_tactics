defmodule TacticsWeb.DemoController do
  @moduledoc false
  # Recorded matches, for anyone to download.
  use TacticsWeb, :controller

  alias Tactics.Matches

  @most_listed 100

  # The largest id that the database can hold. It raises for a larger one.
  @max_id 0x7FFFFFFFFFFFFFFF

  def index(conn, _params) do
    squads = :tactics |> Application.fetch_env!(Tactics.Rooms) |> Keyword.fetch!(:squads)
    render(conn, :index, demos: Matches.list(@most_listed), most_listed: @most_listed, squads: squads)
  end

  def show(conn, %{"id" => id}) do
    case fetch_demo(id) do
      {:ok, %{file_name: file_name, json: json}} -> send_download(conn, {:binary, json}, filename: file_name)
      {:error, :not_found} -> conn |> put_status(:not_found) |> text("Not Found")
    end
  end

  defp fetch_demo(id) do
    case Integer.parse(id) do
      {id, ""} when id in 1..@max_id -> Matches.fetch_demo(id)
      _ -> {:error, :not_found}
    end
  end
end
