defmodule TacticsWeb.NameController do
  @moduledoc false
  # A LiveView cannot write to the session, and the name has to outlive a reload.
  use TacticsWeb, :controller

  @max_length 20

  def create(conn, %{"id" => room_id, "name" => name}) when is_binary(name) do
    conn =
      case name |> String.trim() |> String.slice(0, @max_length) do
        "" -> conn
        name -> put_session(conn, "player_name", name)
      end

    redirect(conn, to: ~p"/r/#{room_id}")
  end
end
