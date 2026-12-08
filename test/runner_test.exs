defmodule ExBacktester.RunnerTest do
  # Not async: a backtest drives the app's single Broker, Recorder and DataFeed.
  use ExUnit.Case, async: false

  alias ExBacktester.Runner
  alias ExBacktester.Strategy.{SmaCrossover, MeanReversion}

  @csv "priv/data/sample.csv"

  defp specs do
    [
      {SmaCrossover, [name: :sma_test, ticker: "SAMPLE", fast: 5, slow: 20, qty: 10]},
      {MeanReversion, [name: :meanrev_test, ticker: "SAMPLE", window: 20, entry: 2.0, exit: 0.0, qty: 10]}
    ]
  end

  # The web UI runs many backtests in one VM, so a run must leave nothing behind:
  # no strategy processes still registered, no accounts carried into the next run,
  # and a Recorder that is subscribed to the feed again.
  test "the same backtest twice in one VM gives the same result" do
    first = Runner.backtest(@csv, "SAMPLE", specs())
    second = Runner.backtest(@csv, "SAMPLE", specs())

    assert first.results == second.results
    assert first.benchmark == second.benchmark
    assert Enum.all?(first.results, &(length(&1.equity) == length(first.bars)))
  end

  test "strategies are stopped when the run ends" do
    Runner.backtest(@csv, "SAMPLE", specs())
    assert Process.whereis(:sma_test) == nil
    assert Process.whereis(:meanrev_test) == nil
  end
end
