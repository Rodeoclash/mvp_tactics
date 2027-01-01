defmodule Tactics.Repo do
  use Ecto.Repo,
    otp_app: :tactics,
    adapter: Ecto.Adapters.Postgres
end
