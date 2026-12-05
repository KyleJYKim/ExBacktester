defmodule Mix.Tasks.Backtest do
  @shortdoc "Run a backtest over a CSV of daily bars"

  @moduledoc """
  Run one or both strategies over a CSV of daily OHLCV bars.

    mix backtest
    mix backtest --strategy sma
    mix backtest --data priv/data/sample.csv --ticker SAMPLE --qty 50
    mix backtest --strategy sma --fast 5 --slow 20
    mix backtest --ticker AAPL --from 2020-01-01 --to 2023-12-31

  ## Options

    * `--data`      - path to the CSV (default: `priv/data/<ticker>.csv` if `--ticker`
                      is given, else `priv/data/sample.csv`)
    * `--ticker`    - ticker symbol to tag bars with (default `SAMPLE`)
    * `--from`      - first bar to replay, YYYY-MM-DD (default: first in the file)
    * `--to`        - last bar to replay, YYYY-MM-DD (default: last in the file)
    * `--strategy`  - `sma`, `meanrev`, or `both` (default `both`)
    * `--qty`       - shares per order (default 100)
    * `--fast`      - SMA fast window (default 10)
    * `--slow`      - SMA slow window (default 30)
    * `--window`    - mean-reversion lookback (default 20)
    * `--entry`     - mean-reversion entry z-score (default 2.0)
    * `--verbose`   - log every fill and rejected order (default: only the table)

  The table ends with a buy-and-hold row: `--qty` shares bought at the first
  close under the Broker's fee, held to the end. That is the baseline to beat.

  The CSV must have the header `Date,Open,High,Low,Close,Volume`.
  Get real data with `mix data.fetch TICKER`.

  Strategies start with empty rolling windows at `--from`: a 30-day SMA trades
  only from its 30th bar in the window.
  """

  use Mix.Task

  alias ExBacktester.Runner
  alias ExBacktester.Strategy.{SmaCrossover, MeanReversion}

  @switches [
    data: :string,
    ticker: :string,
    from: :string,
    to: :string,
    strategy: :string,
    qty: :integer,
    fast: :integer,
    slow: :integer,
    window: :integer,
    entry: :float,
    verbose: :boolean
  ]

  @impl Mix.Task
  def run(argv) do
    {opts, _rest, invalid} = OptionParser.parse(argv, strict: @switches)

    unless invalid == [] do
      name = Enum.map_join(invalid, ", ", fn {name, _} -> name end)
      Mix.raise("unknown or malformed option(s): #{name}\n\nSee: mix help backtest")
    end

    # The app owns the supervision tree, so it must be running before any process (Broker, DataFeed, ...) can be called.
    Mix.Task.run("app.start")

    # Strategies log each fill at info and each rejection at debug; on years of
    # real data that buries the results table. Warnings and errors still show.
    Logger.configure(level: if(opts[:verbose], do: :debug, else: :warning))

    ticker = Keyword.get(opts, :ticker, "SAMPLE")

    data =
      cond do
        opts[:data] -> opts[:data]
        opts[:ticker] -> Mix.Tasks.Data.Fetch.default_path(ticker)
        true -> "priv/data/sample.csv"
      end
    qty = Keyword.get(opts, :qty, 100)

    unless File.exists?(data) do
      hint = if opts[:ticker] && !opts[:data], do: "\nFetch it with: mix data.fetch #{ticker}", else: ""
      Mix.raise("data file not found: #{data}#{hint}")
    end

    run_opts = [
      from: parse_date(opts[:from], "--from"),
      to: parse_date(opts[:to], "--to"),
      benchmark_qty: qty
    ]

    specs = build_specs(Keyword.get(opts, :strategy, "both"), opts, ticker, qty)

    try do
      Runner.run(data, ticker, specs, run_opts)
    rescue
      # bad header, unparsable row, or no bars in the range
      e in ArgumentError -> Mix.raise(Exception.message(e))
    end
  end

  defp parse_date(nil, _flag), do: nil

  defp parse_date(s, flag) do
    case Date.from_iso8601(s) do
      {:ok, date} -> date
      {:error, _} -> Mix.raise("#{flag} must be YYYY-MM-DD, got #{inspect(s)}")
    end
  end

  defp build_specs("sma", opts, ticker, qty), do: [sma_spec(opts, ticker, qty)]
  defp build_specs("meanrev", opts, ticker, qty), do: [meanrev_spec(opts, ticker, qty)]
  defp build_specs("both", opts, ticker, qty), do: [sma_spec(opts, ticker, qty), meanrev_spec(opts, ticker, qty)]
  defp build_specs(other, _opts, _ticker, _qty) do
    Mix.raise("unknown strategy #{inspect(other)} - expected sma, meanrev, or both")
  end

  defp sma_spec(opts, ticker, qty) do
    fast = Keyword.get(opts, :fast, 10)
    slow = Keyword.get(opts, :slow, 30)

    if fast >= slow do
      Mix.raise("--fast (#{fast}) must be smaller than --slow (#{slow})")
    end

    {SmaCrossover,
      [
        name: :"sma_#{fast}_#{slow}",
        ticker: ticker,
        fast: fast,
        slow: slow,
        qty: qty
      ]
    }
  end

  defp meanrev_spec(opts, ticker, qty) do
    window = Keyword.get(opts, :window, 20)
    entry = Keyword.get(opts, :entry, 2.0)

    {MeanReversion,
      [
        name:  :"meanrev_#{window}",
        ticker: ticker,
        window: window,
        entry: entry,
        exit: 0.0,
        qty: qty
      ]
    }
  end
end
