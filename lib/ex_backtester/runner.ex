defmodule ExBacktester.Runner do
  @moduledoc """
  Orchestrates a single backtest: load data, start strategies, wire teh Recorder, replay, then print the metrics table.

  ## The one ordering rule that matters

  The Recorder samples each strategy's equity when it receives a bar, and it must sample "after" teh strategies have traded on that same bar.
  The DataFeed dispatches to subscribers in the order they subscribed, so the Recorder has to subscribe 'last'.
  `run/2` enforces this by starting all strategies (and waiting for each to finish subscribing) before it calls `Recorder.track/1`, which triggers the Recorder's own subscription path.

  Get this backwards and every equity sample is off by one bar -- a textbook silent bug,
  which is why the ordering is spelled out here rather than left to chance.
  """

  alias ExBacktester.{DataFeed, Broker, BuyAndHold, Recorder, Metrics, Data.CSV, StrategySupervisor}

  @doc """
  Run a backtest.

    - `csv_path`  : path to an OHLCV CSV
    - `ticker`    : ticker symbol to tag the bars with
    - `specs`     : list of `{module, opts}` strategy child specs
    - `opts`      : `from:` / `to:` dates (inclusive) to replay only part of the file;
                    `benchmark_qty:` shares for the buy-and-hold row (default 100, nil for none)

  Returns a list of `%{name, ...metrics...}` maps and also prints a table.
  """
  def run(csv_path, ticker, specs, opts \\ []) do
    %{bars: bars, results: results, benchmark: benchmark} = backtest(csv_path, ticker, specs, opts)
    print_table(results, benchmark, bars)
    results ++ List.wrap(benchmark)
  end

  @doc """
  Run a backtest and return everything it produced, without printing.
  Same arguments as `run/4`. Returns

      %{bars: [Bar.t()], results: [result], benchmark: result | nil}

  where each result is `%{name, trades, fills, equity, final_equity, total_return,
  sharpe, max_drawdown}`: `equity` has one value per bar, `fills` lists every
  fill oldest first, `trades` is how many there were.

  ## Safe to call again in the same VM

  The web UI runs many backtests in one VM, all through the one Broker, Recorder
  and DataFeed. So a run resets them first and stops its strategies when it ends,
  even if it fails. Two runs at once would interleave on those shared processes,
  so runs take a lock and go one at a time; a second caller waits its turn.
  """
  def backtest(csv_path, ticker, specs, opts \\ []) do
    :global.trans({__MODULE__, :run}, fn -> do_backtest(csv_path, ticker, specs, opts) end, [node()], :infinity)
  end

  defp do_backtest(csv_path, ticker, specs, opts) do
    bars = CSV.load!(csv_path, ticker, opts)
    stop_leftover_strategies()
    :ok = Broker.reset()
    :ok = Recorder.reset()
    :ok = DataFeed.load(bars)

    pids = start_strategies(specs)

    try do
      names = Enum.map(specs, fn {_module, opts} -> Keyword.fetch!(opts, :name) end)

      # Recorder subscribes last, so it samples equity after strategies trade.
      Enum.each(names, &Recorder.track/1)

      {:ok, _n} = DataFeed.run()

      %{
        bars: bars,
        results: Enum.map(names, &summarise/1),
        benchmark: buy_and_hold(bars, Keyword.get(opts, :benchmark_qty, 100))
      }
    after
      Enum.each(pids, &DynamicSupervisor.terminate_child(StrategySupervisor, &1))
    end
  end

  # The `after` above does not run if the process running the backtest is killed
  # (e.g. the web page that started it was closed): an exit signal from a linked
  # process ends it on the spot. Its strategies then stay registered, and the next
  # run's start_child would fail with :already_started. Runs hold the lock, so any
  # strategy still running now belongs to a run that is already over.
  defp stop_leftover_strategies do
    for {_, pid, _, _} <- DynamicSupervisor.which_children(StrategySupervisor), is_pid(pid) do
      DynamicSupervisor.terminate_child(StrategySupervisor, pid)
    end
  end

  defp start_strategies(specs) do
    Enum.map(specs, fn {module, opts} ->
      {:ok, pid} = DynamicSupervisor.start_child(StrategySupervisor, {module, opts})
      # Sync barrier: block until this strategy's handle_continue has run and it has subscribed.
      # Guarantees subscribe order.
      _ = module.trades(Keyword.fetch!(opts, :name))
      pid
    end)
  end

  # Not a strategy process: computed from the bars, outside the Broker.
  defp buy_and_hold(_bars, nil), do: nil

  defp buy_and_hold(bars, qty) do
    {curve, shares} = BuyAndHold.equity_curve(bars, qty)
    first = hd(bars)

    fills =
      if shares > 0 do
        gross = shares * first.close
        [%{date: first.date, side: :buy, ticker: first.ticker, qty: shares, price: first.close, fee: gross * Broker.fee_rate()}]
      else
        []
      end

    # A fixed name plus a `shares` field, not :"buy_hold_#{shares}": atoms are never
    # garbage-collected, and in the web UI `shares` comes from a form field.
    :buy_hold |> summary(curve, fills) |> Map.put(:shares, shares)
  end

  defp summarise(name) do
    curve = Recorder.equity_curve(name)
    fills = Enum.reverse(Broker.account(name).trades)
    summary(name, curve, fills)
  end

  defp summary(name, curve, fills) do
    %{
      name: name,
      trades: length(fills),
      fills: fills,
      equity: curve,
      final_equity: List.last(curve) || Broker.starting_cash(),
      total_return: Metrics.total_return(curve),
      sharpe: Metrics.sharpe(curve),
      max_drawdown: Metrics.max_drawdown(curve)
    }
  end

  defp print_table(results, benchmark, bars) do
    first = hd(bars)

    IO.puts(
      "\n#{first.ticker} #{first.date} -> #{List.last(bars).date} | #{length(bars)} bars | " <>
        "starting cash #{fmt_money(Broker.starting_cash())}\n"
    )

    IO.puts(
      String.pad_trailing("strategy", 20) <>
      String.pad_leading("trades", 8) <>
      String.pad_leading("final_eq", 14) <>
      String.pad_leading("return", 10) <>
      String.pad_leading("sharpe", 9) <>
      String.pad_leading("max dd", 9)
    )

    IO.puts(String.duplicate("-", 70))

    Enum.each(results, &print_row/1)

    if benchmark do
      IO.puts(String.duplicate("-", 70))
      print_row(benchmark)
    end

    IO.puts("")
  end

  defp print_row(r) do
    IO.puts(
      String.pad_trailing(label(r), 20) <>
      String.pad_leading(to_string(r.trades), 8) <>
      String.pad_leading(fmt_money(r.final_equity), 14) <>
      String.pad_leading(fmt_pct(r.total_return), 10) <>
      String.pad_leading(fmt(r.sharpe), 9) <>
      String.pad_leading(fmt_pct(r.max_drawdown), 9)
    )
  end

  defp label(%{name: :buy_hold, shares: shares}), do: "buy_hold_#{shares}"
  defp label(r), do: to_string(r.name)

  defp fmt_money(x), do: :erlang.float_to_binary(x * 1.0, decimals: 2)
  defp fmt(x), do: :erlang.float_to_binary(x * 1.0, decimals: 2)
  defp fmt_pct(x), do: :erlang.float_to_binary(x * 100.0, decimals: 2) <> "%"
end
