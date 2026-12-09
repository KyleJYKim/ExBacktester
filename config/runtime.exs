import Config

# Read when the app starts (not when it compiles), so `PORT=4002 mix phx.server` works.
if port = System.get_env("PORT") do
  config :ex_backtester, ExBacktesterWeb.Endpoint, http: [ip: {127, 0, 0, 1}, port: String.to_integer(port)]
end
