defmodule ExBacktesterWeb.Router do
  @moduledoc """
  The map from URL to code: "a GET request for / is answered by PageController.home".

  See ui/GUIDE.md, step 1.
  """

  use Phoenix.Router

  get "/", ExBacktesterWeb.PageController, :home
end
