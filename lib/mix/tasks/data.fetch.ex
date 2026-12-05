defmodule Mix.Tasks.Data.Fetch do
  @shortdoc "Download adjusted daily bars from Tiingo into priv/data/"

  @moduledoc """
  Download a ticker's daily bars from Tiingo and cache them as CSV, so backtests
  run offline on exactly the same data every time.

    export TIINGO_API_KEY=...        # free account at tiingo.com
    mix data.fetch AAPL              # all history -> priv/data/aapl.csv
    mix data.fetch SPY --from 2010-01-01 --to 2024-12-31
    mix backtest --ticker AAPL --from 2020-01-01 --to 2023-12-31

  Prices are split- and dividend-adjusted (see `ExBacktester.Data.Tiingo`).
  Fetching again overwrites the file: adjusted history changes after every
  dividend, so re-fetching can change past prices slightly.

  ## Options

    * `--from` - first date, YYYY-MM-DD (default: earliest available)
    * `--to`   - last date, YYYY-MM-DD (default: latest available)
    * `--out`  - output path (default `priv/data/<ticker>.csv`)
  """

  use Mix.Task

  alias ExBacktester.Data.{CSV, Tiingo}

  @switches [from: :string, to: :string, out: :string]

  @impl Mix.Task
  def run(argv) do
    {opts, args, invalid} = OptionParser.parse(argv, strict: @switches)

    unless invalid == [] do
      Mix.raise("unknown or malformed option(s): #{Enum.map_join(invalid, ", ", &elem(&1, 0))}")
    end

    ticker =
      case args do
        [ticker] -> String.upcase(ticker)
        _ -> Mix.raise("usage: mix data.fetch TICKER [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--out PATH]")
      end

    from = parse_date(opts[:from], "--from")
    to = parse_date(opts[:to], "--to")
    out = opts[:out] || default_path(ticker)

    case Tiingo.fetch(ticker, from: from, to: to) do
      {:ok, bars} ->
        :ok = CSV.dump!(out, bars)
        Mix.shell().info("#{ticker}: #{length(bars)} bars, #{hd(bars).date} -> #{List.last(bars).date}, wrote #{out}")

      {:error, reason} ->
        Mix.raise(reason)
    end
  end

  @doc false
  def default_path(ticker), do: Path.join("priv/data", String.downcase(ticker) <> ".csv")

  defp parse_date(nil, _flag), do: nil

  defp parse_date(s, flag) do
    case Date.from_iso8601(s) do
      {:ok, date} -> date
      {:error, _} -> Mix.raise("#{flag} must be YYYY-MM-DD, got #{inspect(s)}")
    end
  end
end
