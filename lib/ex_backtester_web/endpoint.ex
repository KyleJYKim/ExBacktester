defmodule ExBacktesterWeb.Endpoint do
  @moduledoc """
  The front door. Every HTTP request passes through the plugs below, top to bottom,
  like stations on a conveyor belt; each one may read or change the request
  (`conn`), and the last one, the Router, decides which page answers it.

  See ui/GUIDE.md, steps 1 and 2.
  """

  use Phoenix.Endpoint, otp_app: :ex_backtester

  # The session is a small signed cookie. LiveView reads it twice: on the first
  # HTTP request and again when the websocket connects, so both must use the same options.
  @session_options [store: :cookie, key: "_ex_backtester_key", signing_salt: "bt-session", same_site: "Lax"]

  # Step 2: the LiveView websocket. After the first page load the browser keeps
  # this connection open; form events go up it and page updates come down it.
  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]]

  # Step 2: the JavaScript that runs LiveView in the browser. Phoenix ships it
  # ready-built inside its packages, so no JS build tool is needed:
  #   /assets/phoenix.min.js and /assets/phoenix_live_view.min.js
  plug Plug.Static, at: "/assets", from: {:phoenix, "priv/static"}, only: ~w(phoenix.min.js)
  plug Plug.Static, at: "/assets", from: {:phoenix_live_view, "priv/static"}, only: ~w(phoenix_live_view.min.js)

  # In dev, recompile changed .ex files on the next request: edit, save, reload the browser.
  if code_reloading? do
    plug Phoenix.CodeReloader
  end

  # Log each request ("GET / ... Sent 200 in 1ms").
  plug Plug.Logger

  # Turn a form submission's body into `conn.params`.
  plug Plug.Parsers, parsers: [:urlencoded, :multipart]

  plug Plug.Session, @session_options

  # Hand the request to the Router.
  plug ExBacktesterWeb.Router
end
