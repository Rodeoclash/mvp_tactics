defmodule TacticsWeb.HomeLive do
  @moduledoc false
  use TacticsWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <main>
      <h1>Isometric tactics</h1>
      <p>The harness is not built yet.</p>
    </main>
    """
  end
end
