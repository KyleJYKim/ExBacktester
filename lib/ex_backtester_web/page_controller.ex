defmodule ExBacktesterWeb.PageController do
  @moduledoc """
  Step 1's page: plain HTML, built once per request and sent back.
  It is a static page: nothing on it changes until you reload.
  Step 2 replaces it with a LiveView, which can change in place.

  See ui/GUIDE.md, step 1.
  """

  use Phoenix.Controller, formats: [:html]

  alias ExBacktester.Broker

  @doc "Step 1's example."
  # def about(conn, _params), do: html(conn, "<p>about<p>")

  def home(conn, _params) do
    # Data files the backtester can already use, e.g. ["aapl", "sample"].
    tickers =
      "priv/data/*.csv"
      |> Path.wildcard()
      |> Enum.map(&Path.basename(&1, ".csv"))
      |> Enum.sort()

    html(conn, """
    <!DOCTYPE html>
    <html>
      <head><meta charset="utf-8"><title>ExBacktester</title></head>
      <body style="font-family: system-ui; margin: 2rem">
        <h1>Hello from ExBacktester</h1>
        <p>This page was built by Elixir code in
           <code>lib/ex_backtester_web/page_controller.ex</code> at #{Time.utc_now() |> Time.truncate(:second)} UTC.</p>
        <p>Starting cash per strategy: #{:erlang.float_to_binary(Broker.starting_cash(), decimals: 2)}</p>
        <p>Data files found: #{Enum.join(tickers, ", ")}</p>
      </body>
    </html>
    """)
  end
end
