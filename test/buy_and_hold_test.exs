defmodule ExBacktester.BuyAndHoldTest do
  use ExUnit.Case, async: true

  alias ExBacktester.{Bar, Broker, BuyAndHold}

  defp bars(closes) do
    closes
    |> Enum.with_index(1)
    |> Enum.map(fn {c, d} ->
      %Bar{ticker: "X", date: Date.new!(2024, 1, d), open: c, high: c, low: c, close: c, volume: 1}
    end)
  end

  test "buys at the first close with the Broker's fee, then marks to market" do
    {curve, shares} = BuyAndHold.equity_curve(bars([100.0, 110.0, 90.0]), 10, 10_000.0)
    fee = 10 * 100.0 * Broker.fee_rate()

    assert shares == 10
    assert_in_delta Enum.at(curve, 0), 10_000.0 - fee, 1.0e-9
    assert_in_delta Enum.at(curve, 1), 10_000.0 - fee + 10 * 10.0, 1.0e-9
    assert_in_delta Enum.at(curve, 2), 10_000.0 - fee - 10 * 10.0, 1.0e-9
  end

  test "buys only what the cash allows, fee included" do
    # 10 shares at 100 cost 1001 with the fee: 1000 cash buys 9
    {curve, shares} = BuyAndHold.equity_curve(bars([100.0, 200.0]), 10, 1_000.0)
    assert shares == 9
    assert_in_delta List.last(curve), 1_000.0 - 9 * 100.0 * (1 + Broker.fee_rate()) + 9 * 200.0, 1.0e-9
  end

  test "no bars, no curve" do
    assert BuyAndHold.equity_curve([], 10, 1_000.0) == {[], 0}
  end
end
