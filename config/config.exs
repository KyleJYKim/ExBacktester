import Config

# The web UI's endpoint: the front door every browser request comes through.
#
#   (no `server:`)  the endpoint process starts with the app but opens no port,
#                   so `mix test`, `mix backtest` and the bench work as before.
#                   `mix phx.server` turns the server on. Writing `server: false`
#                   here would override that and the page would never come up.
#   secret_key_base / signing_salt
#                   sign the session cookie and the LiveView connection so a browser
#                   cannot forge them. These values are for local use only:
#                   anything deployed must read them from the environment.
config :ex_backtester, ExBacktesterWeb.Endpoint,
  url: [host: "localhost"],
  # 4001, not Phoenix's usual 4000, which another local app already uses.
  # Override with PORT=4002 mix phx.server (config/runtime.exs).
  http: [ip: {127, 0, 0, 1}, port: 4001],
  adapter: Bandit.PhoenixAdapter,
  secret_key_base: "local-dev-only-1mH8c0bq3vQe8Yp4cTqG0d6m2Xw9rKjL7sN5aZ1fU3hV8yB2nE4tP6oR0iW7gD",
  live_view: [signing_salt: "bt-ui-salt"],
  # Recompile changed code on the next browser request, in dev only.
  code_reloader: config_env() == :dev,
  pubsub_server: ExBacktester.PubSub,
  render_errors: [formats: [html: ExBacktesterWeb.ErrorHTML], layout: false]

# Elixir 1.18+ ships a JSON module; Phoenix can use it instead of the Jason package.
config :phoenix, :json_library, JSON

# Phoenix logs one line per request; keep it.
config :logger, :console, format: "$time [$level] $message\n"

# Dev server: one line per request; strategies' fills (debug) stay out of it.
if config_env() == :dev do
  config :logger, level: :info
end

# Tests: only warnings and errors.
if config_env() == :test do
  config :logger, level: :warning
end
