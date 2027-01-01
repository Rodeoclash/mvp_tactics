defmodule Tactics.Repo do
  use Boundary

  use Ecto.Repo,
    otp_app: :tactics,
    adapter: Ecto.Adapters.Postgres
end
