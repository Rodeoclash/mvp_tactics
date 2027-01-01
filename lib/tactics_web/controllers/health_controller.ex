defmodule TacticsWeb.HealthController do
  @moduledoc false
  use TacticsWeb, :controller

  # Called by the health checks of the image and of Coolify, and by scripts/deploy.sh.
  def live(conn, _params) do
    text(conn, "ok")
  end
end
