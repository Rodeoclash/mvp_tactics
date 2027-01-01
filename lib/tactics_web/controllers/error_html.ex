defmodule TacticsWeb.ErrorHTML do
  @moduledoc false

  # Called by the endpoint, see render_errors in config/config.exs.
  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
