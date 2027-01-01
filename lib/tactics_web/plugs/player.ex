defmodule TacticsWeb.Plugs.Player do
  @moduledoc false
  # Gives every browser a token, by which a room knows its player again after a reload.

  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if get_session(conn, "player_token"),
      do: conn,
      else: put_session(conn, "player_token", Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false))
  end
end
