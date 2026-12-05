defmodule ExBacktester.BuyAndHold do
  @moduledoc """
  The baseline every strategy has to beat: buy on the first bar, never sell.

  Same rules as the Broker gives the strategies, so the comparison is fair:
  the buy fills at the first bar's close, pays the same fee, and equity is marked
  to market at each close (no exit fee, as for an open strategy position).

  Pure: bars in, equity curve out. It does not go through the Broker, so it
  cannot disturb the strategies' accounts.
  """

  alias ExBacktester.{Bar, Broker}

  @doc """
  Equity after each bar, oldest first, holding `qty` shares bought at the first close.
  If `qty` shares cost more than the cash, buys as many as the cash allows
  (the Broker would reject the order outright). Returns `{curve, shares}`.
  """
  @spec equity_curve([Bar.t()], pos_integer(), float()) :: {[float()], non_neg_integer()}
  def equity_curve(bars, qty, cash \\ Broker.starting_cash())

  def equity_curve([], _qty, _cash), do: {[], 0}

  def equity_curve([first | _] = bars, qty, cash) do
    price = first.close
    fee_rate = Broker.fee_rate()
    affordable = trunc(cash / (price * (1 + fee_rate)))
    shares = min(qty, affordable)
    cash_left = cash - shares * price * (1 + fee_rate)

    {Enum.map(bars, &(cash_left + shares * &1.close)), shares}
  end
end
