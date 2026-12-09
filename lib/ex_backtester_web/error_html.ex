defmodule ExBacktesterWeb.ErrorHTML do
  @moduledoc "What the browser sees on an error: just the status, e.g. \"Not Found\"."

  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
