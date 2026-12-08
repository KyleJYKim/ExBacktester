defmodule ExBacktesterWeb.Endpoint do
  @moduledoc """
  The front door. Every HTTP request passes through the plugs below, top to bottom,
  like stations on a conveyor belt; each one may read or change the request
  (`conn`), and the last one, the Router, decides which page answers it.

  See ui/GUIDE.md, step 1.
  """

  use Phoenix.Endpoint, otp_app: :ex_backtester

  # Log each request ("GET / ... Sent 200 in 1ms").
  plug Plug.Logger

  # Turn a form submission's body into `conn.params`.
  plug Plug.Parsers, parsers: [:urlencoded, :multipart]

  # Hand the request to the Router.
  plug ExBacktesterWeb.Router
end
